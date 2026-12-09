#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "LyricsTranslation.h"
#import "SGChatGPTAccount.h"
#import "SGChatGPTSettings.h"
#import "SGChatGPTTranslation.h"
#import "SGChatGPTPronouns.h"

void SGChatGPTPresentResult(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(title) message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static NSString *accountStatus(void) {
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    if (account.busy) return @"Connecting to ChatGPT…";
    return account.signedIn ? @"Connected" : @"Signed out";
}

static NSString *planStatus(void) {
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    if (account.limited) return @"Usage limit reached";
    if (!account.signedIn) return @"Sign-in required";
    if (!account.planGranted) return @"Plan permission required";
    if (account.accessIssue) return @"ChatGPT access needs attention";
    return account.inferenceVerified ? @"Inference verified" : @"Permission granted";
}

static NSString *reasoningName(NSString *effort) {
    return @{@"none": @"None", @"minimal": @"Minimal", @"low": @"Low", @"medium": @"Medium",
        @"high": @"High", @"xhigh": @"Extra high"}[effort ?: @""] ?: @"Automatic";
}

@interface SGChatGPTSettingsPage : SGModPage
@end

@implementation SGChatGPTSettingsPage {
    BOOL _previewing, _checkingInstant;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:SGChatGPTAccountDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:SGLyricsTranslationsDidChangeNotification object:nil];
    [self rebuildSections];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuildSections];
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    if (account.planGranted && !account.models && !account.limited) {
        [account modelsRefreshing:NO done:^(NSArray *models, NSError *error) {}];
    }
}

- (void)accountChanged:(NSNotification *)notification { [self rebuildSections]; }

- (void)translationSettingsChanged {
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
}

- (void)error:(NSError *)error {
    if (error && error.code != SGChatGPTCancelled && error.code != SGChatGPTChanged)
        SGChatGPTPresentResult(SGTopController(), @"ChatGPT Account", SGChatGPTErrorText(error));
}

- (void)connect:(NSString *)client consent:(BOOL)consent {
    __weak typeof(self) weakSelf = self;
    [SGChatGPTAccount.shared connectFrom:SGTopController() client:client consent:consent done:^(NSError *error) {
        [weakSelf translationSettingsChanged];
        if (error) { [weakSelf error:error]; return; }
        NSString *key = @"spotifyglass.lyrics.chatgpt-account.welcome";
        if (![NSUserDefaults.standardUserDefaults boolForKey:key]) {
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
            SGChatGPTPresentResult(SGTopController(), @"Your ChatGPT plan is enabled",
                SGL(@"Eligible translations use your ChatGPT plan. Review usage and limits in ChatGPT settings."));
        }
    }];
}

- (void)accounts {
    __weak typeof(self) weakSelf = self;
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *profile in account.registrations) {
        NSString *client = profile[@"client"];
        if ([client isEqual:account.clientID] && account.signedIn) continue;
        NSString *name = [profile[@"email"] length] ? profile[@"email"] : @"ChatGPT Account";
        [rows addObject:SGActionRow(name, profile[@"label"], ^{ [weakSelf connect:client consent:NO]; })];
    }
    [rows addObject:SGActionRow(@"Add ChatGPT account", nil, ^{ [weakSelf connect:nil consent:NO]; })];
    SGShowPage(self, [[SGModPage alloc] initWithTitle:@"Switch account" intro:nil sections:@[SGSection(nil, rows)] footer:nil]);
}

- (void)preview {
    if (_previewing || _checkingInstant) return;
    _previewing = YES;
    [self rebuildSections];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *text in @[@"I kept the light on after you left.", @"The rain drew rivers on the glass.",
                             @"I kept the light on after you left.", @"By morning, the room had learned your silence."]) {
        SGKaraokeLine *line = [SGKaraokeLine new];
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        line.words = @[word];
        [lines addObject:line];
    }
    __weak typeof(self) weakSelf = self;
    SGChatGPTTranslate(nil, lines, SGLyricsTranslationTarget(), @{@"language": @"en"}, SGChatGPTPreview,
        ^(NSArray *translations, SGTranslationSource *source, NSError *error) {
        SGChatGPTSettingsPage *self = weakSelf;
        if (!self) return;
        self->_previewing = NO;
        [self rebuildSections];
        if (error) [self error:error];
        else SGChatGPTPresentResult(self, @"Translation preview", [translations componentsJoinedByString:@"\n"]);
    });
}

- (void)verifyInstant {
    if (_previewing || _checkingInstant) return;
    _checkingInstant = YES;
    [self rebuildSections];
    __weak typeof(self) weakSelf = self;
    SGChatGPTVerifyInstant(SGLyricsTranslationTarget(), ^(NSArray *lines, SGTranslationSource *source, NSError *error) {
        SGChatGPTSettingsPage *self = weakSelf;
        if (!self) return;
        self->_checkingInstant = NO;
        if (!error && lines.count) {
            [NSUserDefaults.standardUserDefaults setObject:@"instant" forKey:SGChatGPTProfileKey];
            [self translationSettingsChanged];
        }
        [self rebuildSections];
        if (error && error.code != SGChatGPTCancelled && error.code != SGChatGPTChanged) {
            NSNumber *http = error.userInfo[@"http_status"];
            NSString *code = SGChatGPTString(error.userInfo[@"service_code"]);
            NSString *message = SGChatGPTErrorText(error);
            if (http.integerValue > 0) message = [message stringByAppendingFormat:@"\nchat-latest · HTTP %@%@", http,
                code.length ? [@" · " stringByAppendingString:code] : @""];
            SGChatGPTPresentResult(self, @"Instant", message);
        } else if (!error) {
            SGChatGPTPresentResult(self, @"Instant verified", [lines componentsJoinedByString:@"\n"]);
        }
    });
}

- (void)rebuildSections {
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    __weak typeof(self) weakSelf = self;
    NSMutableArray *profile = [NSMutableArray arrayWithObjects:SGStatRow(@"Connection", ^{ return accountStatus(); }),
        SGStatRow(@"ChatGPT plan permission", ^{ return planStatus(); }), nil];
    if (account.signedIn && account.email.length) [profile addObject:SGStatRow(@"Email", ^{ return account.email; })];
    if (!account.busy) {
        if (!account.signedIn) [profile addObject:SGActionRow(@"Continue with ChatGPT", nil, ^{ [weakSelf connect:account.clientID consent:NO]; })];
        else {
            NSString *title = account.planGranted ? @"Reconnect" : @"Enable ChatGPT plan";
            [profile addObject:SGActionRow(title, nil, ^{ [weakSelf connect:account.clientID consent:!account.planGranted]; })];
            [profile addObject:SGActionRow(@"Sign out", nil, ^{
                [account signOut:^(NSError *error) { [weakSelf translationSettingsChanged]; [weakSelf error:error]; }];
            })];
        }
        [profile addObject:SGActionRow(@"Switch account", nil, ^{ [weakSelf accounts]; })];
    }
    [profile addObject:SGLinkRow(@"Manage usage", nil, @"https://chatgpt.com/settings/usage")];
    if (account.limited) [profile addObject:SGActionRow(@"Retry after checking usage", nil, ^{ [account allowUsageRetry]; [weakSelf translationSettingsChanged]; })];

    NSMutableArray *configuration = [NSMutableArray array];
    if (!SGChatGPTChosen()) [configuration addObject:SGActionRow(@"Use ChatGPT for lyrics", nil, ^{
        [prefs setObject:SGChatGPTProvider forKey:SGKeyAITranslator];
        [weakSelf translationSettingsChanged];
    })];
    BOOL instant = [SGChatGPTTranslationProfile() isEqual:@"instant"];
    SGModRow *mode = SGMenuRow(@"ChatGPT translation mode", @[@"Instant", @"Work", @"Codex (unavailable)"],
        ^NSString *{ return [SGChatGPTTranslationProfile() isEqual:@"instant"] ? @"Instant" : @"Work"; },
        ^(NSInteger index) {
            if (index == 2) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    SGChatGPTPresentResult(SGTopController(), @"Codex", SGL(@"This build has no Codex connection."));
                });
                return;
            }
            if (index < 0 || index > 1) return;
            if (index == 0 && !account.instantVerified) {
                dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf verifyInstant]; });
                return;
            }
            [prefs setObject:index == 0 ? @"instant" : @"work" forKey:SGChatGPTProfileKey];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf translationSettingsChanged]; });
        });
    mode.subtitle = SGL(instant ? @"Uses the Instant model through Responses API. Availability depends on your ChatGPT plan."
                               : @"Uses Responses API with the selected model and reasoning effort.");
    [configuration addObject:mode];
    [configuration addObject:SGStatRow(@"Instant status", ^NSString *{
        SGChatGPTSettingsPage *self = weakSelf;
        if (self && self->_checkingInstant) return @"Checking Instant…";
        return account.instantVerified ? @"Instant verified" : @"Instant needs a successful test";
    })];
    if (account.planGranted && !account.limited && !_checkingInstant && !_previewing) {
        [configuration addObject:SGActionRow(@"Test Instant", @"Translate one sample line before enabling Instant.",
            ^{ [weakSelf verifyInstant]; })];
    }
    NSArray<NSDictionary *> *catalog = account.models;
    NSString *selected = [prefs stringForKey:SGChatGPTModelKey];
    NSDictionary *current = SGChatGPTModel(catalog, selected);
    if (!instant && catalog.count && account.planGranted) {
        NSMutableArray *names = [NSMutableArray arrayWithObject:@"Automatic"];
        for (NSDictionary *model in catalog) [names addObject:SGChatGPTString(model[@"display_name"]) ?: model[@"slug"]];
        [configuration addObject:SGMenuRow(@"AI model", names, ^NSString *{
            if (!selected.length) return @"Automatic";
            return current ? (SGChatGPTString(current[@"display_name"]) ?: selected) : selected;
        }, ^(NSInteger index) {
            if (index < 0 || index >= (NSInteger)names.count) return;
            if (!index) [prefs removeObjectForKey:SGChatGPTModelKey];
            else [prefs setObject:catalog[index - 1][@"slug"] forKey:SGChatGPTModelKey];
            [prefs removeObjectForKey:SGChatGPTEffortKey];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf translationSettingsChanged]; });
        })];
        if (selected.length && !current) [configuration addObject:SGStatRow(@"Model unavailable", ^{ return selected; })];
    }
    if (account.planGranted && !account.limited) [configuration addObject:SGActionRow(@"Refresh model list", nil, ^{
        [account modelsRefreshing:YES done:^(NSArray *models, NSError *error) { [weakSelf error:error]; }];
    })];
    NSArray *efforts = SGChatGPTModelEfforts(current);
    if (!instant && efforts.count) {
        NSMutableArray *labels = [NSMutableArray arrayWithObject:@"Automatic"];
        for (NSString *effort in efforts) [labels addObject:reasoningName(effort)];
        [configuration addObject:SGMenuRow(@"Reasoning effort", labels, ^{ return reasoningName([prefs stringForKey:SGChatGPTEffortKey]); },
            ^(NSInteger index) {
            if (index == 0) [prefs removeObjectForKey:SGChatGPTEffortKey];
            else if (index > 0 && index <= (NSInteger)efforts.count) [prefs setObject:efforts[index - 1] forKey:SGChatGPTEffortKey];
        })];
    }
    NSArray *styles = @[@"prompt", @"literal", @"emotional"], *styleNames = @[@"Follow custom prompt", @"Literal translation", @"Emotional translation"];
    [configuration addObject:SGLyricsTranslationLanguageRow()];
    [configuration addObject:SGMenuRow(@"Translation style", styleNames, ^NSString *{
        NSUInteger index = [styles indexOfObject:[prefs stringForKey:SGChatGPTStyleKey] ?: @"prompt"];
        return styleNames[index == NSNotFound ? 0 : index];
    }, ^(NSInteger index) {
        if (index >= 0 && index < (NSInteger)styles.count) [prefs setObject:styles[index] forKey:SGChatGPTStyleKey];
    })];
    [configuration addObject:SGActionRow(@"Custom translation prompt", nil, ^{ SGOpenChatGPTPromptEditor(); })];
    if (account.planGranted && !account.limited && !_previewing && !_checkingInstant) {
        [configuration addObject:SGActionRow(@"Test prompt", @"Translate a short original sample using the saved prompt", ^{ [weakSelf preview]; })];
    }
    if (_previewing || _checkingInstant) [configuration addObject:SGActionRow(@"Cancel translation", nil, ^{ SGChatGPTCancelTranslation(nil); })];
    [configuration addObject:SGSwitchRow(@"Full song context", @"Include the entire original song in each request", SGChatGPTFullContextKey)];
    [configuration addObject:SGOptionRow(@"Look up duet voices before translating",
        @"May use additional plan usage. Confirmed assignments are saved for this recording.", SGChatGPTResearchVoicesKey)];
    [configuration addObject:SGOptionRow(@"Translate automatically", @"Send eligible lyrics when opened", SGChatGPTAutoKey)];
    [configuration addObject:SGSwitchRow(@"Save translations", @"Keep validated results on this iPhone", SGChatGPTSaveKey)];
    [self replaceSettingsSections:@[
        SGNotedSection(@"ChatGPT Account", profile, @"Lyrics, song details, and your translation prompt are sent to OpenAI. Eligible requests use your ChatGPT plan."),
        SGSection(@"AI configuration", configuration),
    ]];
}
@end

SGModRow *SGChatGPTSettingsRow(void) {
    SGModRow *row = SGIndexedPageRow(@"ChatGPT Account", ^UIViewController *{
        return [[SGChatGPTSettingsPage alloc] initWithTitle:@"ChatGPT Account" intro:nil sections:@[] footer:nil];
    });
    row.searchAliases = @[@"Continue with ChatGPT", @"Custom translation prompt", @"Manage usage", @"AI model"];
    row.value = ^{ return accountStatus(); };
    return row;
}
