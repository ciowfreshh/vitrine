#import <SafariServices/SafariServices.h>
#import <Security/Security.h>
#import "SGChatGPTAccount.h"
#import "SGChatGPTOAuth.h"
#import "SGChatGPTWire.h"

NSNotificationName const SGChatGPTAccountDidChange = @"Vitrine.ChatGPTAccountDidChange";
static NSString *const kVaultService = @"Vitrine.ChatGPTAccount";
static NSString *const kTokenPath = @"/api/accounts/oauth/token";

typedef void (^SGChatGPTTokenBlock)(NSString *, NSError *);
typedef void (^SGChatGPTCatalogBlock)(NSArray<NSDictionary *> *, NSError *);

@interface SGChatGPTNoRedirect : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SGChatGPTNoRedirect
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion { completion(nil); }
@end

NSURLSessionConfiguration *SGChatGPTSessionConfig(NSTimeInterval timeout) {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPShouldSetCookies = NO;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = timeout;
    config.timeoutIntervalForResource = timeout;
    return config;
}

static NSError *transportProblem(NSError *error) {
    return SGChatGPTError(error.code == NSURLErrorTimedOut ? SGChatGPTTimeout : SGChatGPTConnection);
}

static NSURLSession *session(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        session = [NSURLSession sessionWithConfiguration:SGChatGPTSessionConfig(25) delegate:[SGChatGPTNoRedirect new] delegateQueue:nil];
    });
    return session;
}

static void request(NSURL *url, NSDictionary *form, NSString *bearer,
                    void (^done)(NSDictionary *, NSHTTPURLResponse *, NSError *)) {
    if (!url) { done(nil, nil, SGChatGPTError(SGChatGPTUnsupportedRequest)); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 25;
    if (form) {
        request.HTTPMethod = @"POST";
        [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody = SGChatGPTForm(form);
        if (!request.HTTPBody) { done(nil, nil, SGChatGPTError(SGChatGPTUnsupportedRequest)); return; }
    }
    if (bearer.length) [request setValue:[@"Bearer " stringByAppendingString:bearer] forHTTPHeaderField:@"Authorization"];
    [[session() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSDictionary *json = data.length <= 2 * 1024 * 1024 ? SGChatGPTDictionary(SGChatGPTJSON(data)) : nil;
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, http, error ? transportProblem(error) : nil); });
    }] resume];
}

static NSError *httpError(NSDictionary *json, NSHTTPURLResponse *http) {
    return SGChatGPTResponseError(json, http.statusCode, [http valueForHTTPHeaderField:@"x-request-id"],
        [http valueForHTTPHeaderField:@"Retry-After"]);
}

static NSDictionary *vaultQuery(void) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: kVaultService, (__bridge id)kSecAttrAccount: @"oauth-registrations-v1",
             (__bridge id)kSecAttrSynchronizable: @NO};
}

static NSMutableDictionary *readVault(BOOL *failed) {
    NSMutableDictionary *query = [vaultQuery() mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef data = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &data);
    if (status == errSecItemNotFound) return [NSMutableDictionary dictionary];
    if (status != errSecSuccess || !data) { *failed = YES; return nil; }
    NSDictionary *vault = SGChatGPTDictionary(SGChatGPTJSON((__bridge_transfer NSData *)data));
    *failed = !vault;
    return [vault mutableCopy];
}

static BOOL writeVault(NSDictionary *vault) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:vault options:0 error:nil];
    if (!data) return NO;
    NSDictionary *query = vaultQuery();
    NSDictionary *value = @{(__bridge id)kSecValueData: data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)value);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:value];
        item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    return status == errSecSuccess;
}

static NSDictionary *clearTokens(NSDictionary *record) {
    NSMutableDictionary *mapping = [record mutableCopy];
    [mapping removeObjectsForKeys:@[@"access", @"refresh", @"idToken", @"scopes", @"expiry", @"earliest", @"verified", @"limited", @"instantVerified"]];
    return mapping;
}

@interface SGChatGPTAttempt : NSObject
@property (nonatomic) SGChatGPTLoopback *listener;
@property (nonatomic) SFSafariViewController *browser;
@property (nonatomic) NSURL *redirect;
@property (nonatomic, copy) NSString *state, *nonce, *verifier, *client;
@property (nonatomic, copy) void (^done)(NSError *);
@property (nonatomic) BOOL responding;
@end
@implementation SGChatGPTAttempt
@end

@interface SGChatGPTAccount () <SFSafariViewControllerDelegate>
@end

@implementation SGChatGPTAccount {
    NSMutableDictionary *_vault;
    BOOL _vaultFailed, _revoking;
    SGChatGPTAttempt *_attempt;
    NSMutableArray<SGChatGPTTokenBlock> *_refreshing;
    NSMutableArray<SGChatGPTCatalogBlock> *_loadingModels;
    NSDate *_modelDate;
    NSError *_admissionError;
}

+ (SGChatGPTAccount *)shared {
    static SGChatGPTAccount *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SGChatGPTAccount new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _vault = readVault(&_vaultFailed);
    return self;
}

- (NSString *)clientID { return SGChatGPTString(_vault[@"active"]); }
- (NSDictionary *)accounts { return SGChatGPTDictionary(_vault[@"accounts"]); }
- (NSDictionary *)record { return self.clientID ? SGChatGPTDictionary(self.accounts[self.clientID]) : nil; }
- (NSString *)email { return SGChatGPTString([self record][@"email"]); }
- (BOOL)signedIn { return !_vaultFailed && SGChatGPTValidToken(SGChatGPTString([self record][@"idToken"])); }
- (BOOL)planGranted { return self.signedIn && SGChatGPTGranted(SGChatGPTString([self record][@"scopes"])); }
- (BOOL)inferenceVerified { return self.planGranted && [[self record][@"verified"] boolValue]; }
- (BOOL)instantVerified { return self.planGranted && [[self record][@"instantVerified"] boolValue]; }

- (BOOL)recordInstantVerified:(BOOL)verified {
    if (!self.planGranted) return NO;
    if (self.instantVerified == verified) return YES;
    NSMutableDictionary *record = [[self record] mutableCopy];
    if (verified) record[@"instantVerified"] = @YES;
    else [record removeObjectForKey:@"instantVerified"];
    if (![self store:record client:self.clientID activate:NO]) return NO;
    [self announce];
    return YES;
}

- (BOOL)limited { return [[self record][@"limited"] boolValue]; }
- (BOOL)busy { return _attempt || _revoking; }
- (NSError *)accessIssue { return _admissionError; }

- (NSArray<NSDictionary *> *)registrations {
    NSMutableArray *profiles = [NSMutableArray array];
    for (NSString *client in [self.accounts.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *record = SGChatGPTDictionary(self.accounts[client]);
        if (!record || !SGChatGPTIssuedClient(client)) continue;
        NSString *label = SGChatGPTHash([client dataUsingEncoding:NSUTF8StringEncoding]);
        [profiles addObject:@{@"client": client, @"email": SGChatGPTString(record[@"email"]) ?: @"",
            @"label": [label substringToIndex:8]}];
    }
    return profiles;
}

- (void)announce {
    [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTAccountDidChange object:nil];
}

- (BOOL)store:(NSDictionary *)record client:(NSString *)client activate:(BOOL)activate {
    if (!record || !client.length) return NO;
    NSMutableDictionary *vault = [_vault mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *accounts = [self.accounts mutableCopy] ?: [NSMutableDictionary dictionary];
    accounts[client] = record;
    vault[@"accounts"] = accounts;
    if (activate) vault[@"active"] = client;
    if (!writeVault(vault)) { _vaultFailed = YES; [self announce]; return NO; }
    _vault = vault;
    _vaultFailed = NO;
    return YES;
}

- (void)bumpRevision {
    _revision++;
    _models = nil;
    _modelDate = nil;
    _admissionError = nil;
    NSArray *refreshes = [_refreshing copy], *models = [_loadingModels copy];
    _refreshing = nil;
    _loadingModels = nil;
    NSError *changed = SGChatGPTError(SGChatGPTChanged);
    for (SGChatGPTTokenBlock done in refreshes) done(nil, changed);
    for (SGChatGPTCatalogBlock done in models) done(nil, changed);
}

- (void)finishAttempt:(SGChatGPTAttempt *)attempt error:(NSError *)error {
    if (_attempt != attempt) return;
    _attempt = nil;
    [attempt.listener stop];
    void (^done)(NSError *) = attempt.done;
    attempt.done = nil;
    SFSafariViewController *browser = attempt.browser;
    attempt.browser = nil;
    browser.delegate = nil;
    [self announce];
    if (browser.presentingViewController && !browser.isBeingDismissed) {
        [browser dismissViewControllerAnimated:YES completion:^{ done(error); }];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ done(error); });
    }
}

- (void)connectFrom:(UIViewController *)presenter client:(NSString *)client consent:(BOOL)consent
               done:(void (^)(NSError *))done {
    if (self.busy || _refreshing.count) { done(SGChatGPTError(SGChatGPTBusy)); return; }
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController ||
        (client && !self.accounts[client])) { done(SGChatGPTError(SGChatGPTSignIn)); return; }
    if (_vaultFailed || !_vault) _vault = readVault(&_vaultFailed);
    if (_vaultFailed) { done(SGChatGPTError(SGChatGPTStorage)); return; }
    if (!SGChatGPTString(_vault[@"host"])) {
        NSMutableDictionary *vault = [_vault mutableCopy];
        vault[@"host"] = [@"urn:uuid:" stringByAppendingString:NSUUID.UUID.UUIDString.lowercaseString];
        if (!writeVault(vault)) { done(SGChatGPTError(SGChatGPTStorage)); return; }
        _vault = vault;
    }
    SGChatGPTAttempt *attempt = [SGChatGPTAttempt new];
    attempt.client = client;
    attempt.state = SGChatGPTRandomSecret();
    attempt.nonce = SGChatGPTRandomSecret();
    attempt.verifier = SGChatGPTRandomSecret();
    attempt.done = done;
    if (!attempt.state || !attempt.nonce || !attempt.verifier) { done(SGChatGPTError(SGChatGPTSignIn)); return; }
    _attempt = attempt;
    [self announce];
    attempt.listener = [SGChatGPTLoopback new];
    __weak typeof(self) weakSelf = self;
    __weak SGChatGPTAttempt *pending = attempt;
    __weak UIViewController *weakPresenter = presenter;
    [attempt.listener start:^(NSURL *redirect) {
        SGChatGPTAccount *self = weakSelf;
        SGChatGPTAttempt *current = pending;
        if (!self || !current || self->_attempt != current) return;
        current.redirect = redirect;
        NSDictionary *old = current.client ? SGChatGPTDictionary(self.accounts[current.client]) : nil;
        NSURL *url = SGChatGPTAuthorizeURL(current.client, self->_vault[@"host"], redirect, current.state, current.nonce,
            SGChatGPTChallenge(current.verifier), consent, SGChatGPTString(old[@"email"]));
        UIViewController *presenter = weakPresenter;
        if (!url || !presenter.viewIfLoaded.window || presenter.presentedViewController) {
            [self finishAttempt:current error:SGChatGPTError(SGChatGPTSignIn)];
            return;
        }
        current.browser = [[SFSafariViewController alloc] initWithURL:url];
        current.browser.delegate = self;
        [presenter presentViewController:current.browser animated:YES completion:nil];
    } accept:^BOOL(NSURL *url) {
        SGChatGPTAccount *self = weakSelf;
        SGChatGPTAttempt *current = pending;
        if (!self || !current || self->_attempt != current || current.responding) return NO;
        NSDictionary *reply = SGChatGPTCallback(url, current.redirect, current.state, current.client);
        if (!reply) return NO;
        current.responding = YES;
        dispatch_async(dispatch_get_main_queue(), ^{ [self exchange:reply attempt:current]; });
        return YES;
    } failed:^{
        [weakSelf finishAttempt:pending error:SGChatGPTError(SGChatGPTSignIn)];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (pending) [weakSelf finishAttempt:pending error:SGChatGPTError(SGChatGPTTimeout)];
    });
}

- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller {
    if (_attempt.browser != controller) return;
    if (_attempt.responding) {
        _attempt.browser = nil;
    } else {
        [self finishAttempt:_attempt error:SGChatGPTError(SGChatGPTCancelled)];
    }
}

- (void)exchange:(NSDictionary *)reply attempt:(SGChatGPTAttempt *)attempt {
    if (_attempt != attempt) return;
    if (reply[@"error"]) {
        [self finishAttempt:attempt error:SGChatGPTError([reply[@"error"] isEqual:@"access_denied"] ? SGChatGPTConsent : SGChatGPTSignIn)];
        return;
    }
    NSString *client = reply[@"client"];
    NSURL *url = [NSURL URLWithString:[SGChatGPTIssuer stringByAppendingString:kTokenPath]];
    request(url, @{@"grant_type": @"authorization_code", @"client_id": client, @"code": reply[@"code"],
        @"code_verifier": attempt.verifier, @"redirect_uri": attempt.redirect.absoluteString, @"resource": SGChatGPTResource}, nil,
        ^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (self->_attempt != attempt) return;
        if (error || response.statusCode != 200) {
            [self finishAttempt:attempt error:error ?: SGChatGPTError(SGChatGPTSignIn)];
            return;
        }
        NSString *identity = SGChatGPTString(json[@"id_token"]);
        NSURL *keys = [NSURL URLWithString:[SGChatGPTIssuer stringByAppendingString:@"/.well-known/jwks.json"]];
        request(keys, nil, nil, ^(NSDictionary *jwks, NSHTTPURLResponse *http, NSError *keysError) {
            if (self->_attempt != attempt) return;
            if (keysError || http.statusCode != 200) {
                [self finishAttempt:attempt error:keysError ?: SGChatGPTError(SGChatGPTInvalidIdentity)];
                return;
            }
            NSDate *now = NSDate.date;
            NSDictionary *claims = SGChatGPTVerifyID(identity, SGChatGPTArray(jwks[@"keys"]), client, attempt.nonce, now);
            NSDictionary *old = SGChatGPTDictionary(self.accounts[client]);
            if (!claims || (old && ![old[@"sub"] isEqual:claims[@"sub"]])) {
                [self finishAttempt:attempt error:SGChatGPTError(SGChatGPTInvalidIdentity)];
                return;
            }
            BOOL granted = SGChatGPTGranted(SGChatGPTString(json[@"scope"]));
            NSMutableDictionary *record = granted ? [SGChatGPTTokenSet(json, nil, now) mutableCopy] : [NSMutableDictionary dictionary];
            if (!record) { [self finishAttempt:attempt error:SGChatGPTError(SGChatGPTSignIn)]; return; }
            record[@"idToken"] = identity;
            record[@"sub"] = claims[@"sub"];
            record[@"email"] = SGChatGPTString(claims[@"email"]);
            if (![self store:record client:client activate:YES]) {
                [self finishAttempt:attempt error:SGChatGPTError(SGChatGPTStorage)];
                return;
            }
            [self bumpRevision];
            [self finishAttempt:attempt error:granted ? nil : SGChatGPTError(SGChatGPTConsent)];
            if (granted) [self modelsRefreshing:YES done:^(NSArray *models, NSError *error) {}];
        });
    });
}

- (void)accessTokenReplacing:(NSString *)rejected done:(SGChatGPTTokenBlock)done {
    if (_vaultFailed) { done(nil, SGChatGPTError(SGChatGPTStorage)); return; }
    if (_attempt) { done(nil, SGChatGPTError(SGChatGPTBusy)); return; }
    if (!self.signedIn || _revoking) { done(nil, SGChatGPTError(SGChatGPTSignIn)); return; }
    if (!self.planGranted) { done(nil, SGChatGPTError(SGChatGPTConsent)); return; }
    if (self.limited) { done(nil, SGChatGPTError(SGChatGPTUsageLimit)); return; }
    if (_admissionError) { done(nil, _admissionError); return; }
    if (_refreshing) { [_refreshing addObject:[done copy]]; return; }
    NSDictionary *record = [self record];
    NSString *client = self.clientID, *access = SGChatGPTString(record[@"access"]), *refresh = SGChatGPTString(record[@"refresh"]);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    BOOL fresh = [record[@"expiry"] doubleValue] > now + 60;
    BOOL live = [record[@"expiry"] doubleValue] > now;
    BOOL rejectedCurrent = rejected.length && [rejected isEqual:access];
    BOOL canRefresh = [record[@"earliest"] doubleValue] <= now;
    if (!rejectedCurrent && SGChatGPTValidToken(access) && (fresh || (live && (!canRefresh || !refresh.length)))) {
        done(access, nil);
        return;
    }
    if (!SGChatGPTValidToken(refresh) || !canRefresh) { done(nil, SGChatGPTError(SGChatGPTSignIn)); return; }
    _refreshing = [NSMutableArray arrayWithObject:[done copy]];
    NSUInteger revision = _revision;
    NSURL *url = [NSURL URLWithString:[SGChatGPTIssuer stringByAppendingString:kTokenPath]];
    request(url, @{@"grant_type": @"refresh_token", @"client_id": client, @"refresh_token": refresh, @"resource": SGChatGPTResource}, nil,
        ^(NSDictionary *json, NSHTTPURLResponse *http, NSError *error) {
        if (revision != self->_revision) return;
        NSArray *waiters = [self->_refreshing copy];
        self->_refreshing = nil;
        NSString *nextAccess = nil;
        if (!error && http.statusCode == 200) {
            NSDictionary *set = SGChatGPTTokenSet(json, record, NSDate.date);
            if (!set) {
                [self store:clearTokens(record) client:client activate:NO];
                error = SGChatGPTError(SGChatGPTSignIn);
            } else {
                NSMutableDictionary *updated = [[self record] mutableCopy];
                [updated addEntriesFromDictionary:set];
                if (![self store:updated client:client activate:NO]) error = SGChatGPTError(SGChatGPTStorage);
                else if (!self.planGranted) error = SGChatGPTError(SGChatGPTConsent);
                else nextAccess = SGChatGPTString(set[@"access"]);
            }
        } else if (!error) {
            NSString *code = SGChatGPTString(json[@"error"]) ?: SGChatGPTString(SGChatGPTDictionary(json[@"error"])[@"code"]);
            if (code && [@[@"invalid_grant", @"invalid_refresh_token", @"token_expired", @"refresh_token_expired",
                  @"refresh_token_invalidated", @"refresh_token_reused"] containsObject:code]) {
                BOOL stored = [self store:clearTokens(record) client:client activate:NO];
                error = SGChatGPTError(stored ? SGChatGPTSignIn : SGChatGPTStorage);
            } else {
                error = [code isEqual:@"invalid_client"] ? SGChatGPTError(SGChatGPTRestricted) : httpError(json, http);
            }
        }
        [self announce];
        for (SGChatGPTTokenBlock callback in waiters) callback(nextAccess, error);
    });
}

- (void)modelsRefreshing:(BOOL)force done:(SGChatGPTCatalogBlock)done {
    if (!force && self.planGranted && !self.limited && !_admissionError && _models &&
        [_modelDate timeIntervalSinceNow] > -300) { done(_models, nil); return; }
    if (_loadingModels) { [_loadingModels addObject:[done copy]]; return; }
    _loadingModels = [NSMutableArray arrayWithObject:[done copy]];
    [self loadModelsReplacing:nil revision:_revision];
}

- (void)loadModelsReplacing:(NSString *)rejected revision:(NSUInteger)revision {
    [self accessTokenReplacing:rejected done:^(NSString *bearer, NSError *error) {
        if (revision != self->_revision) return;
        if (!bearer.length) { [self finishModels:nil error:error]; return; }
        NSURL *endpoint = [NSURL URLWithString:[SGChatGPTResource stringByAppendingString:@"/models"]];
        request(endpoint, nil, bearer, ^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
            if (revision != self->_revision) return;
            if (response.statusCode == 401 && !rejected) {
                [self loadModelsReplacing:bearer revision:revision];
                return;
            }
            NSArray *catalog = response.statusCode == 200 ? SGChatGPTCatalog(json) : nil;
            if (!error) error = response.statusCode == 200 && !catalog.count ? SGChatGPTError(SGChatGPTModelMissing) :
                (response.statusCode == 200 ? nil : httpError(json, response));
            if (error) [self noteInferenceError:error];
            [self finishModels:error ? nil : catalog error:error];
        });
    }];
}

- (void)finishModels:(NSArray *)catalog error:(NSError *)error {
    NSArray *callbacks = [_loadingModels copy];
    _loadingModels = nil;
    if (catalog) { _models = [catalog copy]; _modelDate = NSDate.date; }
    [self announce];
    for (SGChatGPTCatalogBlock callback in callbacks) callback(catalog, error);
}

- (void)allowUsageRetry {
    if (self.busy || !self.limited) return;
    NSMutableDictionary *record = [[self record] mutableCopy];
    [record removeObjectForKey:@"limited"];
    [self store:record client:self.clientID activate:NO];
    [self announce];
}

- (void)noteInferenceError:(NSError *)error {
    if (error.code == SGChatGPTUsageLimit && !self.limited && self.clientID) {
        NSMutableDictionary *record = [[self record] mutableCopy];
        record[@"limited"] = @YES;
        [self store:record client:self.clientID activate:NO];
        [self announce];
    } else if (error.code == SGChatGPTRestricted || error.code == SGChatGPTSignIn) {
        _admissionError = error;
        [self announce];
    }
}

- (void)noteCompletedInference {
    if (!self.inferenceVerified && self.clientID) {
        NSMutableDictionary *record = [[self record] mutableCopy];
        record[@"verified"] = @YES;
        [self store:record client:self.clientID activate:NO];
        [self announce];
    }
}

- (void)signOut:(void (^)(NSError *))done {
    if (self.busy || _refreshing.count) { done(SGChatGPTError(SGChatGPTBusy)); return; }
    NSString *client = self.clientID;
    NSDictionary *record = [self record];
    if (!record || !self.signedIn) { done(nil); return; }
    _revoking = YES;
    [self bumpRevision];
    [self announce];
    NSString *refresh = SGChatGPTString(record[@"refresh"]);
    void (^finish)(BOOL) = ^(BOOL confirmed) {
        if (!self->_revoking) return;
        BOOL stored = [self store:clearTokens(record) client:client activate:NO];
        self->_revoking = NO;
        [self announce];
        done(!stored ? SGChatGPTError(SGChatGPTStorage) : !confirmed ? SGChatGPTError(SGChatGPTRevokeUnconfirmed) : nil);
    };
    if (!SGChatGPTValidToken(refresh)) { finish(YES); return; }
    NSURL *discovery = [NSURL URLWithString:[SGChatGPTIssuer stringByAppendingString:@"/.well-known/openid-configuration"]];
    request(discovery, nil, nil, ^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (!self->_revoking) return;
        NSURL *endpoint = [json[@"issuer"] isEqual:SGChatGPTIssuer] ? SGChatGPTIssuerURL(json[@"revocation_endpoint"]) : nil;
        if (error || response.statusCode != 200 || !endpoint) { finish(NO); return; }
        [self revoke:refresh client:client at:endpoint attempt:0 done:finish];
    });
}

- (void)revoke:(NSString *)refresh client:(NSString *)client at:(NSURL *)url attempt:(NSUInteger)attempt done:(void (^)(BOOL))done {
    if (!_revoking) return;
    request(url, @{@"token": refresh, @"token_type_hint": @"refresh_token", @"client_id": client}, nil,
        ^(NSDictionary *json, NSHTTPURLResponse *http, NSError *error) {
        if (!self->_revoking) return;
        NSTimeInterval delay = SGChatGPTRetryDelay([http valueForHTTPHeaderField:@"Retry-After"], NSDate.date, attempt);
        if (attempt < 2 && delay <= 20 && (error || http.statusCode >= 500 || http.statusCode == 429)) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [self revoke:refresh client:client at:url attempt:attempt + 1 done:done];
            });
        } else done(!error && http.statusCode == 200);
    });
}

- (void)forgetLocalAccounts {
    if (_attempt) [self finishAttempt:_attempt error:SGChatGPTError(SGChatGPTCancelled)];
    _revoking = NO;
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)vaultQuery());
    _vaultFailed = status != errSecSuccess && status != errSecItemNotFound;
    _vault = [NSMutableDictionary dictionary];
    [self bumpRevision];
    [self announce];
}
@end
