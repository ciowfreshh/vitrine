#import "Core/SGLanguage.h"
#import "SGLibraryScan.h"
#import "SGLibraryModel.h"
#import "SGLibraryOriginal.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "SGLibraryStore.h"
#import "Shared/Lyrics/Lyrics.h"
#include <math.h>
#import <CommonCrypto/CommonDigest.h>

NSNotificationName const SGLibraryScanDidChange = @"syna.lyricsLibrary.scan";
NSString *const SGLibrarySourcePreference = @"spotifyglass.synaLibrary.authorizedSource";
static NSString *const resumeKey = @"spotifyglass.synaLibrary.resumeScan";
static NSString *const lastAccountKey = @"spotifyglass.synaLibrary.lastScanAccount";
static NSString *const spotifyHost = @"spclient.wg.spotify.com";
static NSString *const webHost = @"api.spotify.com";
static NSString *const savedTracksURL = @"https://api.spotify.com/v1/me/tracks?limit=50&offset=0";
static NSString *const fallbackCollection = @"https://spclient.wg.spotify.com/context-resolve/v1/spotify:collection:tracks";

static BOOL transientStatus(NSInteger status) {
    return status == 0 || status == 408 || status == 429 || (status >= 500 && status <= 599);
}

static NSTimeInterval retryDelay(NSHTTPURLResponse *response, NSUInteger attempt) {
    NSString *value = [response valueForHTTPHeaderField:@"Retry-After"];
    NSScanner *scanner = [NSScanner scannerWithString:value ?: @""];
    double seconds = 0;
    if ([scanner scanDouble:&seconds] && scanner.isAtEnd && isfinite(seconds) && seconds >= 0)
        return MAX(1, seconds);
    if (value.length) {
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
        NSTimeInterval until = [[formatter dateFromString:value] timeIntervalSinceNow];
        if (until > 0) return until;
    }
    return (response.statusCode == 429 ? 30.0 : 2.0) * (1 << MIN(attempt, 2u));
}

static NSDictionary *dict(id object) { return [object isKindOfClass:NSDictionary.class] ? object : nil; }
static NSArray *list(id object) { return [object isKindOfClass:NSArray.class] ? object : nil; }
static NSString *string(id object) { return [object isKindOfClass:NSString.class] ? object : nil; }

NSSet<NSString *> *SGLibraryScannedLikedIDs(void) {
    NSString *account = [NSUserDefaults.standardUserDefaults stringForKey:lastAccountKey];
    NSDictionary *plan = [SGLibraryLocalStore() scanRecord:@"plan" account:account error:nil];
    NSArray *tracks = list(plan[@"tracks"]);
    return [plan[@"pagesComplete"] boolValue] && tracks ? [NSSet setWithArray:tracks] : nil;
}

NSURL *SGLibrarySpotifyPageURL(NSString *address) {
    if (![address isKindOfClass:NSString.class] || !address.length || address.length > 8192) return nil;
    if ([address hasPrefix:@"hm://"]) address = [@"https://spclient.wg.spotify.com/" stringByAppendingString:[address substringFromIndex:5]];
    if ([address hasPrefix:@"/"] && ![address hasPrefix:@"//"]) address = [@"https://spclient.wg.spotify.com" stringByAppendingString:address];
    NSURLComponents *parts = [NSURLComponents componentsWithString:address];
    NSString *path = parts.URL.path;
    if (![parts.scheme.lowercaseString isEqual:@"https"] || parts.user || parts.password || parts.port || parts.fragment) return nil;
    NSString *host = parts.host.lowercaseString;
    if ([host isEqual:webHost]) return [path isEqual:@"/v1/me/tracks"] ? parts.URL : nil;
    if (![host isEqual:spotifyHost] || (![path hasPrefix:@"/context-resolve/"] && ![path hasPrefix:@"/context/"] &&
         ![path hasPrefix:@"/playlist/"] && ![path hasPrefix:@"/collection/"])) return nil;
    return parts.URL;
}

static NSArray<NSString *> *artistsIn(id value) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id item in list(value)) {
        NSString *name = string(item) ?: string(dict(item)[@"name"]);
        if (name.length && ![names containsObject:name]) [names addObject:name];
    }
    return names;
}

// Context-resolve may return the canonical collection URI even when /v1/me
// is unavailable to the native session. Accept only an explicit Spotify owner.
NSString *SGLibraryCollectionOwner(id json) {
    NSDictionary *root = dict(json);
    if (!root) return nil;
    for (NSDictionary *context in @[root, dict(root[@"context"]) ?: @{}, dict(root[@"collection"]) ?: @{}]) {
        NSDictionary *metadata = dict(context[@"metadata"]);
        for (NSString *key in @[@"uri", @"context_uri", @"owner_uri"]) {
            NSArray *candidates = @[context[key] ?: NSNull.null, metadata[key] ?: NSNull.null];
            for (id candidate in candidates) {
                NSArray *parts = [string(candidate) componentsSeparatedByString:@":"];
                if (parts.count < 3 || ![parts[0] isEqual:@"spotify"] || ![parts[1] isEqual:@"user"]) continue;
                BOOL collection = parts.count == 4 && [parts[3] isEqual:@"collection"];
                BOOL explicitOwner = parts.count == 3 && [key isEqual:@"owner_uri"];
                if ((collection || explicitOwner) && [parts[2] length] && [parts[2] length] <= 256) return parts[2];
            }
        }
    }
    return nil;
}

// A successful authenticated current-user collection can lack an explicit owner. Persist a scoped
// fingerprint and use its liked-track anchor to recognize the collection after token rotation.
static NSString *scanSessionScope(NSDictionary *headers) {
    NSString *authorization = string(headers[@"authorization"]);
    NSData *data = [authorization dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length || data.length > 8192) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *scope = [NSMutableString stringWithString:@":session:"];
    for (NSUInteger i = 0; i < sizeof digest; i++) [scope appendFormat:@"%02x", digest[i]];
    return scope;
}

BOOL SGLibrarySameCollectionPrefix(NSArray<NSString *> *known, NSArray<NSString *> *current, BOOL complete) {
    if (known.count < 8) return complete && known.count && [known isEqualToArray:current];
    if (current.count < 8) return NO;
    NSArray *anchor = [known subarrayWithRange:NSMakeRange(0, 8)];
    // A few tracks may have been liked since the checkpoint. Require the whole ordered anchor.
    for (NSUInteger i = 0; i <= MIN(8, current.count - 8); i++) {
        if ([anchor isEqualToArray:[current subarrayWithRange:NSMakeRange(i, 8)]]) return YES;
    }
    return NO;
}

NSArray *SGLibraryCollectionPage(id json, NSString **next, NSError **error) {
    *next = nil;
    NSDictionary *response = dict(json);
    if (!response[@"pages"] && !response[@"items"] && !response[@"tracks"])
        response = dict(response[@"context"]) ?: dict(response[@"collection"]) ?: response;
    NSArray *pages = list(response[@"pages"]);
    NSArray *items = list(response[@"items"]);
    if (items) pages = @[@{@"tracks": items, @"next_page_url": string(response[@"next"]) ?: @""}];
    if (!pages && list(response[@"tracks"])) pages = @[response];
    if (!pages) {
        SGLibraryError(error, SGL(@"Invalid Liked Songs page from Spotify."));
        return nil;
    }
    NSMutableArray *tracks = [NSMutableArray array];
    for (id item in pages) {
        NSDictionary *page = dict(item);
        NSArray *pageTracks = list(page[@"tracks"]);
        NSString *pageURL = string(page[@"page_url"]);
        NSString *nextURL = string(page[@"next_page_url"]);
        if (!page || (!pageTracks && !pageURL.length)) {
            SGLibraryError(error, SGL(@"Cannot read Spotify's track list."));
            return nil;
        }
        if (nextURL.length) *next = nextURL;
        if (!pageTracks && pageURL.length) *next = pageURL;
        for (id entry in pageTracks) {
            NSDictionary *item = dict(entry);
            NSDictionary *track = dict(item[@"track"]) ?: item;
            NSString *uri = string(track[@"uri"]);
            if (![uri hasPrefix:@"spotify:track:"]) continue;
            NSString *trackID = [uri substringFromIndex:@"spotify:track:".length];
            if (!SGLibraryTrackID(trackID)) continue;
            NSDictionary *meta = dict(track[@"metadata"]);
            NSString *title = string(track[@"name"]) ?: string(meta[@"title"]) ?: string(meta[@"name"]) ?: string(meta[@"track_name"]) ?: @"";
            NSArray *artists = artistsIn(track[@"artists"] ?: meta[@"artists"]);
            NSString *artist = string(meta[@"artist_name"]) ?: string(meta[@"artist"]);
            if (!artists.count && artist.length) artists = @[artist];
            [tracks addObject:@{@"trackId": trackID, @"uri": uri, @"title": title, @"artists": artists,
                                @"language": @"und", @"source": @"", @"status": @"missing", @"lines": @[]}];
        }
    }
    return tracks;
}

// Spotify's catalog metadata accepts the 128-bit hexadecimal form of the base-62 track ID.
static NSString *hexID(NSString *trackID) {
    const char *digits = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    uint8_t bytes[16] = {0};
    for (NSUInteger i = 0; i < trackID.length; i++) {
        const char *digit = strchr(digits, [trackID characterAtIndex:i]);
        if (!digit) return nil;
        unsigned carry = (unsigned)(digit - digits);
        for (int j = 15; j >= 0; j--) {
            carry += bytes[j] * 62;
            bytes[j] = carry & 255;
            carry >>= 8;
        }
        if (carry) return nil;
    }
    NSMutableString *hex = [NSMutableString stringWithCapacity:32];
    for (NSUInteger i = 0; i < sizeof(bytes); i++) [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

@interface SGLibraryRequestDelegate : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SGLibraryRequestDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

static NSURLSession *scanSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.HTTPShouldSetCookies = NO;
        configuration.URLCredentialStorage = nil;
        configuration.URLCache = nil;
        configuration.timeoutIntervalForRequest = 18;
        configuration.timeoutIntervalForResource = 35;
        session = [NSURLSession sessionWithConfiguration:configuration delegate:[SGLibraryRequestDelegate new] delegateQueue:nil];
    });
    return session;
}

@implementation SGLibraryScanner {
    NSURLSessionDataTask *_task;
    NSURL *_source;
    NSString *_account, *_planID, *_nextPage;
    NSMutableOrderedSet<NSString *> *_tracks;
    NSMutableSet<NSString *> *_pages;
    NSUInteger _generation, _processed, _failed, _missing, _original, _translated;
    BOOL _restart;
    BOOL _contextFallback, _pagesComplete, _retrying, _paused, _complete, _requestedLyrics;
    NSUInteger _total;
    NSMutableOrderedSet<NSString *> *_deferred;
    NSMutableDictionary<NSString *, NSNumber *> *_notBefore;
}

+ (instancetype)shared {
    static SGLibraryScanner *scanner;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ scanner = [self new]; });
    return scanner;
}

- (void)report:(NSString *)text {
    _progress = [text copy];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryScanDidChange object:self];
}

- (void)stop:(NSString *)text {
    _generation++;
    [_task cancel];
    _task = nil;
    _running = NO;
    [self report:text];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
}

- (void)pause {
    if (!_running) return;
    _paused = YES;
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:resumeKey];
    if (_planID && ![self saveProgress]) return;
    [self stop:SGL(@"Paused. Resume to continue from this track.")];
}

- (void)suspendForBackground {
    if (_running) [self stop:SGL(@"Scan paused. Synatify will resume from saved progress.")];
}

- (void)startWithSource:(NSURL *)source {
    [self startWithSource:source automatically:NO restart:NO];
}

- (void)rescanWithSource:(NSURL *)source {
    [self startWithSource:source automatically:NO restart:YES];
}

- (void)resumeIfNeeded {
    NSUserDefaults *preferences = NSUserDefaults.standardUserDefaults;
    if (![preferences boolForKey:resumeKey]) return;
    NSString *address = [preferences stringForKey:SGLibrarySourcePreference];
    [self startWithSource:address.length ? [NSURL URLWithString:address] : nil automatically:YES restart:NO];
}

- (void)startWithSource:(NSURL *)source automatically:(BOOL)automatic restart:(BOOL)restart {
    if (_running) return;
    _planID = nil;
    _source = [source copy];
    _restart = restart;
    if (!_notBefore) _notBefore = [NSMutableDictionary dictionary];
    _running = YES;
    if (!automatic) [NSUserDefaults.standardUserDefaults setBool:YES forKey:resumeKey];
    NSUInteger generation = ++_generation;
    [self report:SGL(@"Connecting to Liked Songs…")];
    __block BOOL receivedHeaders = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (generation == self->_generation && !receivedHeaders)
            [self report:SGL(@"Waiting for Spotify to reconnect and resume…")];
    });
    SGSpclientHeaders(^(NSDictionary *headers) {
        if (generation != self->_generation) return;
        receivedHeaders = YES;
        [self request:[NSURL URLWithString:@"https://api.spotify.com/v1/me"] headers:headers done:^(id json, NSInteger status) {
            NSString *account = string(dict(json)[@"id"]);
            if (account.length && [account lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 256) {
                [self openAccount:account headers:headers automatically:automatic witnessed:NO];
                return;
            }
            [self request:[NSURL URLWithString:fallbackCollection] headers:headers done:^(id collection, NSInteger collectionStatus) {
                if (generation != self->_generation) return;
                NSString *next = nil;
                NSArray *tracks = collectionStatus == 200 ? SGLibraryCollectionPage(collection, &next, nil) : nil;
                if (tracks) {
                    NSString *owner = SGLibraryCollectionOwner(collection) ?: scanSessionScope(headers);
                    if (owner.length) {
                        [self openCollection:owner ids:[tracks valueForKey:@"trackId"] next:next checks:0
                                     headers:headers automatically:automatic];
                        return;
                    }
                }
                [self stop:[NSString stringWithFormat:SGL(@"Spotify returned no valid Liked Songs list (profile %ld, library %ld). Progress is saved."),
                            (long)status, (long)collectionStatus]];
            }];
        }];
    });
}

- (void)openCollection:(NSString *)account ids:(NSArray *)ids next:(NSString *)next checks:(NSUInteger)checks
               headers:(NSDictionary *)headers automatically:(BOOL)automatic {
    NSString *previous = [NSUserDefaults.standardUserDefaults stringForKey:lastAccountKey];
    BOOL rotated = [previous hasPrefix:@":session:"] && ![previous isEqual:account];
    if (rotated && !_restart) {
        NSDictionary *plan = [[self store] scanRecord:@"plan" account:previous error:nil];
        NSArray *known = list(plan[@"tracks"]);
        if (SGLibrarySameCollectionPrefix(known, ids, !next.length)) {
            [self openAccount:previous headers:headers automatically:automatic witnessed:YES];
            return;
        }
        NSURL *page = SGLibrarySpotifyPageURL(next);
        if (page && ids.count < 8 && checks < 3) {
            [self request:page headers:headers done:^(id json, NSInteger status) {
                NSString *following = nil;
                NSArray *tracks = status == 200 ? SGLibraryCollectionPage(json, &following, nil) : nil;
                NSArray *combined = tracks ? [ids arrayByAddingObjectsFromArray:[tracks valueForKey:@"trackId"]] : ids;
                [self openCollection:account ids:combined next:following checks:checks + 1 headers:headers automatically:automatic];
            }];
            return;
        }
    }
    [self openAccount:account headers:headers automatically:automatic witnessed:rotated];
}

- (void)openAccount:(NSString *)account headers:(NSDictionary *)headers automatically:(BOOL)automatic witnessed:(BOOL)witnessed {
    NSString *previous = [NSUserDefaults.standardUserDefaults stringForKey:lastAccountKey];
    if (automatic && previous.length && ![previous isEqual:account] && !witnessed) {
        [self stop:SGL(@"Spotify account changed. Reopen the library.")];
        return;
    }
    _account = [account copy];
    NSError *error;
    NSDictionary *plan = [[self store] scanRecord:@"plan" account:_account error:&error];
    NSDictionary *progress = error ? nil : [[self store] scanRecord:@"progress" account:_account error:&error];
    if (error) {
        [self stop:SGL(@"Cannot read saved progress.")];
        return;
    }
    [NSUserDefaults.standardUserDefaults setObject:account forKey:lastAccountKey];
    NSString *planID = string(plan[@"id"]);
    if (![progress[@"id"] isEqual:planID ?: @""]) progress = nil;
    BOOL finished = [progress[@"complete"] boolValue];
    if (automatic && (finished || [progress[@"paused"] boolValue])) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:resumeKey];
        _running = NO;
        [self report:finished ? SGL(@"Finished scanning Liked Songs.") : nil];
        return;
    }
    if (finished && !_restart) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:resumeKey];
        [self stop:SGL(@"Finished scanning Liked Songs. Scan again to refresh.")];
        return;
    }
    _planID = _restart || !planID.length ? NSUUID.UUID.UUIDString : planID;
    if (_restart || !planID.length) {
        plan = nil;
        progress = nil;
    }
    _tracks = [NSMutableOrderedSet orderedSetWithArray:list(plan[@"tracks"]) ?: @[]];
    _pages = [NSMutableSet setWithArray:list(plan[@"pages"]) ?: @[]];
    _deferred = [NSMutableOrderedSet orderedSetWithArray:list(progress[@"deferred"]) ?: @[]];
    BOOL sessionBound = [account hasPrefix:@":session:"];
    _nextPage = string(plan[@"next"]) ?: (sessionBound ? fallbackCollection : savedTracksURL);
    _contextFallback = sessionBound || [plan[@"fallback"] boolValue];
    _pagesComplete = [plan[@"pagesComplete"] boolValue];
    _retrying = [progress[@"retrying"] boolValue];
    _paused = _complete = NO;
    _total = _tracks.count;
    _processed = MIN([progress[@"processed"] unsignedIntegerValue], [self currentTracks].count);
    _failed = [progress[@"failed"] unsignedIntegerValue];
    _missing = [progress[@"missing"] unsignedIntegerValue];
    _original = [progress[@"original"] unsignedIntegerValue];
    _translated = [progress[@"translated"] unsignedIntegerValue];
    if (!plan && ![self savePlan]) return;
    if (![self saveProgress]) return;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:resumeKey];
    if (_pagesComplete) {
        [self report:[NSString stringWithFormat:SGL(@"Resuming at %lu of %lu tracks."), (unsigned long)_processed, (unsigned long)_total]];
        [self processNextWithHeaders:headers];
    }
    else [self fetchPage:SGLibrarySpotifyPageURL(_nextPage) headers:headers];
}

- (NSMutableOrderedSet<NSString *> *)currentTracks {
    return _retrying ? _deferred : _tracks;
}

- (BOOL)savePlan {
    NSDictionary *plan = @{@"id": _planID, @"tracks": _tracks.array, @"pages": _pages.allObjects,
                           @"next": _nextPage ?: @"", @"pagesComplete": @(_pagesComplete), @"fallback": @(_contextFallback)};
    if ([[self store] saveScanRecord:plan name:@"plan" account:_account error:nil]) return YES;
    [self stop:SGL(@"Could not save the scan list on this device.")];
    return NO;
}

- (BOOL)saveProgress {
    NSDictionary *progress = @{@"id": _planID, @"processed": @(_processed), @"deferred": _deferred.array,
        @"retrying": @(_retrying), @"complete": @(_complete), @"paused": @(_paused),
        @"failed": @(_failed), @"missing": @(_missing), @"original": @(_original), @"translated": @(_translated)};
    if ([[self store] saveScanRecord:progress name:@"progress" account:_account error:nil]) return YES;
    [self stop:SGL(@"Could not save scan progress on this device.")];
    return NO;
}

- (void)request:(NSURL *)url headers:(NSDictionary *)headers done:(void (^)(id json, NSInteger status))done {
    if (_planID && _pagesComplete) _requestedLyrics = YES;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if ([url.host.lowercaseString isEqual:webHost]) {
        [request setValue:headers[@"authorization"] forHTTPHeaderField:@"Authorization"];
    } else {
        request.allHTTPHeaderFields = headers;
    }
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if ([url.host isEqual:spotifyHost] && [url.path hasPrefix:@"/color-lyrics/"])
        [NSURLProtocol setProperty:@YES forKey:SGLyricsOwnRequestKey inRequest:request];
    [self sendRequest:request attempt:0 done:done];
}

- (void)after:(NSTimeInterval)delay perform:(dispatch_block_t)action {
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(delay, 86400) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation == self->_generation) action();
    });
}

- (void)loadRequest:(NSURLRequest *)request reply:(void (^)(id, NSHTTPURLResponse *))reply {
    _task = [scanSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = !error && [response isKindOfClass:NSHTTPURLResponse.class] ? (id)response : nil;
        id json = http.statusCode == 200 && data.length <= 12 * 1024 * 1024 ? SGLibraryReadJSON(data, nil) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ reply(json, http); });
    }];
    [_task resume];
}

- (NSTimeInterval)uptime { return NSProcessInfo.processInfo.systemUptime; }

- (void)sendRequest:(NSURLRequest *)request attempt:(NSUInteger)attempt done:(void (^)(id, NSInteger))done {
    NSString *host = request.URL.host.lowercaseString;
    NSTimeInterval now = [self uptime];
    NSTimeInterval wait = [_notBefore[host] doubleValue] - now;
    if (wait > 0) {
        [self after:wait perform:^{ [self sendRequest:request attempt:attempt done:done]; }];
        return;
    }
    NSUInteger generation = _generation;
    [self loadRequest:request reply:^(id json, NSHTTPURLResponse *http) {
        if (generation != self->_generation) return;
        self->_task = nil;
        NSInteger status = http.statusCode;
        if (_planID && status == 401 && ([host isEqual:webHost] || [host isEqual:spotifyHost])) {
            [self stop:SGL(@"Spotify session expired. Sign in to resume.")];
            return;
        }
        if (status == 429)
            self->_notBefore[host] = @([self uptime] + retryDelay(http, attempt));
        if (transientStatus(status) && attempt < 2) {
            [self report:[NSString stringWithFormat:SGL(@"Processed %lu/%lu tracks · %@ Retrying automatically."),
                          (unsigned long)self->_processed, (unsigned long)self->_total,
                          status == 429 ? SGL(@"The provider asked us to wait.") : SGL(@"Connection interrupted.")]];
            if (status == 429) [self sendRequest:request attempt:attempt + 1 done:done];
            else [self after:retryDelay(http, attempt) perform:^{ [self sendRequest:request attempt:attempt + 1 done:done]; }];
            return;
        }
        done(json, status);
    }];
}

- (SGLibraryStore *)store { return SGLibraryLocalStore(); }

- (void)fetchPage:(NSURL *)url headers:(NSDictionary *)headers {
    if (!url || [_pages containsObject:url.absoluteString] || _pages.count >= 5000) {
        [self stop:SGL(@"Spotify returned an invalid or repeated page. Saved songs are safe.")];
        return;
    }
    [self request:url headers:headers done:^(id json, NSInteger status) {
        NSString *next;
        NSArray *tracks = SGLibraryCollectionPage(json, &next, nil);
        if (!tracks) {
            if (!self->_contextFallback && [url.host isEqual:webHost] && self->_pages.count == 0 &&
                status != 0 && status != 429 && status < 500) {
                [self openCollectionContext:headers];
                return;
            }
            if (self->_contextFallback && self->_pages.count == 0 &&
                ![url.absoluteString isEqual:fallbackCollection] && status != 0 && status != 429 && status < 500) {
                [self fetchOwnerCollection:nil headers:headers];
                return;
            }
            [self stop:[NSString stringWithFormat:SGL(@"Could not load Spotify list (%ld). Resume to retry."), (long)status]];
            return;
        }
        NSUInteger generation = self->_generation;
        dispatch_async(SGLibraryQueue(), ^{
            SGLibraryStore *store = [self store];
            for (NSDictionary *candidate in tracks) @autoreleasepool {
                NSError *error;
                NSDictionary *existing = [store track:candidate[@"trackId"] error:&error];
                NSMutableDictionary *record = [(existing ?: candidate) mutableCopy];
                if (![record[@"title"] length] && [candidate[@"title"] length]) record[@"title"] = candidate[@"title"];
                if (![record[@"artists"] count] && [candidate[@"artists"] count]) record[@"artists"] = candidate[@"artists"];
                if (error || (![record isEqual:existing] && ![store save:record error:&error])) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (generation == self->_generation) [self stop:SGL(@"Cannot save songs on this device.")];
                    });
                    return;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self->_generation) return;
                [self->_tracks addObjectsFromArray:[tracks valueForKey:@"trackId"]];
                [self->_pages addObject:url.absoluteString];
                self->_nextPage = next;
                self->_pagesComplete = !next.length;
                self->_total = self->_tracks.count;
                if (![self savePlan]) return;
                [self report:[NSString stringWithFormat:SGL(@"Found %lu liked songs."), (unsigned long)self->_tracks.count]];
                if (self->_pagesComplete) [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
                if (next.length) [self fetchPage:SGLibrarySpotifyPageURL(next) headers:headers];
                else [self processNextWithHeaders:headers];
            });
        });
    }];
}

- (void)openCollectionContext:(NSDictionary *)headers {
    _contextFallback = YES;
    [self fetchOwnerCollection:[NSString stringWithFormat:@"spotify:user:%@:collection", _account] headers:headers];
}

- (void)fetchOwnerCollection:(NSString *)context headers:(NSDictionary *)headers {
    NSString *url = fallbackCollection;
    NSArray<NSString *> *parts = [context componentsSeparatedByString:@":"];
    if (parts.count == 4 && [parts[0] isEqual:@"spotify"] && [parts[1] isEqual:@"user"] && [parts[3] isEqual:@"collection"]) {
        NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"];
        NSString *account = [parts[2] stringByAddingPercentEncodingWithAllowedCharacters:safe];
        if (account.length && account.length <= 256) {
            url = [NSString stringWithFormat:@"https://%@/context-resolve/v1/spotify:user:%@:collection", spotifyHost, account];
        }
    }
    _nextPage = url;
    if ([self savePlan]) [self fetchPage:SGLibrarySpotifyPageURL(url) headers:headers];
}

- (void)processNextWithHeaders:(NSDictionary *)headers {
    NSOrderedSet<NSString *> *tracks = [self currentTracks];
    if (_processed == tracks.count) {
        if (!_retrying && _deferred.count) {
            _retrying = YES;
            _failed -= MIN(_failed, _deferred.count);
            _processed = 0;
            if (![self saveProgress]) return;
            [self report:[NSString stringWithFormat:SGL(@"Retrying %lu temporary failures…"), (unsigned long)_deferred.count]];
            [self processNextWithHeaders:headers];
            return;
        }
        _complete = YES;
        if (![self saveProgress]) return;
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:resumeKey];
        [self stop:[NSString stringWithFormat:SGL(@"Scanned %lu tracks · %lu originals · %lu translated · %lu missing lyrics · %lu errors."),
                    (unsigned long)_total, (unsigned long)_original, (unsigned long)_translated,
                    (unsigned long)_missing, (unsigned long)_failed]];
        return;
    }
    _requestedLyrics = NO;
    NSString *trackID = tracks[_processed];
    NSUInteger generation = _generation;
    dispatch_async(SGLibraryQueue(), ^{
        NSDictionary *track = [[self store] track:trackID error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) return;
            if (!track) {
                [self finished:nil headers:headers retryLater:NO];
            } else if ([track[@"title"] length] && [track[@"artists"] count]) {
                [self processLyrics:track headers:headers];
            } else {
                [self fetchMetadata:track headers:headers];
            }
        });
    });
}

- (void)fetchMetadata:(NSDictionary *)track headers:(NSDictionary *)headers {
    NSString *identifier = hexID(track[@"trackId"]);
    if (!identifier) {
        [self processLyrics:track headers:headers];
        return;
    }
    NSString *address = [NSString stringWithFormat:@"https://%@/metadata/4/track/%@", spotifyHost, identifier];
    [self request:[NSURL URLWithString:address] headers:headers done:^(id json, NSInteger status) {
        NSDictionary *meta = dict(json);
        NSMutableDictionary *named = [track mutableCopy];
        if (string(meta[@"name"]).length) named[@"title"] = meta[@"name"];
        NSArray *artists = artistsIn(meta[@"artist"] ?: meta[@"artists"]);
        if (artists.count) named[@"artists"] = artists;
        [self processLyrics:named headers:headers];
    }];
}

- (void)processLyrics:(NSDictionary *)track headers:(NSDictionary *)headers {
    if ([track[@"lines"] count]) {
        [self commit:track headers:headers retryLater:NO];
        return;
    }
    if (!_source) {
        [self fetchSpotifyOriginal:track headers:headers];
        return;
    }
    NSURL *url = [_source URLByAppendingPathComponent:[track[@"trackId"] stringByAppendingString:@".json"]];
    // The authorized source receives the public track ID and never receives Spotify session headers.
    [self request:url headers:nil done:^(id json, NSInteger status) {
        NSMutableDictionary *record = [track mutableCopy];
        NSDictionary *candidate = status == 200 ? SGLibraryTrack(json, nil) : nil;
        if ([candidate[@"trackId"] isEqual:track[@"trackId"]] && [candidate[@"lines"] count]) {
            for (NSString *key in @[@"source", @"language", @"lines"]) record[key] = candidate[key];
            if (![record[@"title"] length]) record[@"title"] = candidate[@"title"];
            if (![record[@"artists"] count]) record[@"artists"] = candidate[@"artists"];
            [self commit:record headers:headers retryLater:NO];
        } else {
            [self fetchSpotifyOriginal:track headers:headers];
        }
    }];
}

- (void)fetchSpotifyOriginal:(NSDictionary *)track headers:(NSDictionary *)headers {
    NSString *trackID = track[@"trackId"];
    NSArray<SGKaraokeLine *> *cached = SGKaraokeLinesForTrack(trackID);
    NSDictionary *original = SGLibraryOriginalFromLines(track, cached, SGLyricsCreditFor(trackID));
    if (original) {
        [self commit:original headers:headers retryLater:NO];
        return;
    }
    NSString *address = [NSString stringWithFormat:@"https://%@/color-lyrics/v2/track/%@?format=json&vocalRemoval=false&market=from_token", spotifyHost, trackID];
    [self request:[NSURL URLWithString:address] headers:headers done:^(id json, NSInteger status) {
        NSDictionary *record = SGLibrarySpotifyOriginal(track, json);
        if (record) {
            [self commit:record headers:headers retryLater:NO];
            return;
        }
        [self tryVitrineSources:track headers:headers status:status];
    }];
}

- (void)tryVitrineSources:(NSDictionary *)track headers:(NSDictionary *)headers status:(NSInteger)status {
    if (!SGLyricsEnabled()) {
        [self finishMissing:track headers:headers status:status];
        return;
    }
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = track[@"trackId"];
    query.title = track[@"title"];
    query.artist = [track[@"artists"] firstObject];
    NSUInteger generation = _generation;
    SGLyricsFetchForQuery(query, ^(SGLyricsResult *result) {
        if (generation != self->_generation) return;
        NSDictionary *record = SGLibraryOriginalFromLines(track, result.karaokeLines, result.provider ?: @"syna.lol");
        if (record) [self commit:record headers:headers retryLater:NO];
        else [self finishMissing:track headers:headers status:status];
    });
}

- (void)finishMissing:(NSDictionary *)track headers:(NSDictionary *)headers status:(NSInteger)status {
    NSMutableDictionary *record = [track mutableCopy];
    record[@"status"] = status == 404 || status == 204 ? @"missing" : @"error";
    [self commit:record headers:headers retryLater:transientStatus(status)];
}

- (void)commit:(NSDictionary *)track headers:(NSDictionary *)headers retryLater:(BOOL)retryLater {
    NSUInteger generation = _generation;
    dispatch_async(SGLibraryQueue(), ^{
        SGLibraryStore *store = [self store];
        NSError *error;
        NSDictionary *existing = [store track:track[@"trackId"] error:&error];
        // Imports win over network lyrics. Fill any missing metadata without changing their lines.
        NSMutableDictionary *combined = [existing[@"lines"] count] ? [existing mutableCopy] : [track mutableCopy];
        if (![combined[@"title"] length] && [track[@"title"] length]) combined[@"title"] = track[@"title"];
        if (![combined[@"artists"] count] && [track[@"artists"] count]) combined[@"artists"] = track[@"artists"];
        NSDictionary *candidate = SGLibraryTrack(combined, &error);
        BOOL saved = !error && candidate && ([candidate isEqual:existing] || [store save:candidate error:&error]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) return;
            if (!saved) {
                [self stop:SGL(@"Cannot save lyrics. Progress remains on the current track.")];
                return;
            }
            [self finished:candidate headers:headers retryLater:retryLater];
        });
    });
}

- (void)finished:(NSDictionary *)track headers:(NSDictionary *)headers retryLater:(BOOL)retryLater {
    NSOrderedSet *tracks = [self currentTracks];
    NSString *status = track[@"status"];
    if (SGLibraryHasNamedLyrics(track) && [status isEqual:@"original"]) _original++;
    else if (SGLibraryHasNamedLyrics(track) && [status isEqual:@"translated"]) _translated++;
    else if ([status isEqual:@"missing"]) _missing++;
    else _failed++;
    if (retryLater && !_retrying && ![track[@"lines"] count]) [_deferred addObject:tracks[_processed]];
    _processed++;
    if (![self saveProgress]) return;
    if (_processed == 1 || _processed % 10 == 0) {
        [self report:[NSString stringWithFormat:SGL(@"%@ %lu/%lu songs · %lu with lyrics · %lu missing · %lu errors"),
                      _retrying ? SGL(@"Retrying") : SGL(@"Getting lyrics"), (unsigned long)_processed, (unsigned long)tracks.count, (unsigned long)(_original + _translated),
                      (unsigned long)_missing, (unsigned long)_failed]];
        if (_processed == 1 || _processed % 50 == 0)
            [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
    }
    [self after:_requestedLyrics ? 0.75 : 0 perform:^{ [self processNextWithHeaders:headers]; }];
}
@end
