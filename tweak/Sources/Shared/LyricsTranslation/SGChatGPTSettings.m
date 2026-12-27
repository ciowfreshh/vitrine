#import "SGRemake.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "LyricsTranslation.h"
#import "SGChatGPTAccount.h"
#import "SGChatGPTSettings.h"
#import "SGChatGPTTranslation.h"
#import "SGVietnameseLyrics.h"

static UIViewController *excludedLanguagesPage(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSArray *codes = @[@"vi", @"en", @"zh-Hans", @"zh-Hant", @"ko", @"ja", @"fr", @"es", @"de", @"ru", @"th", @"id", @"pt"];
    NSArray *names = @[@"Tiếng Việt", @"English", @"简体中文", @"繁體中文", @"한국어", @"日本語", @"Français", @"Español", @"Deutsch", @"Русский", @"ไทย", @"Bahasa Indonesia", @"Português"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < codes.count; i++) {
        NSString *code = codes[i];
        SGModRow *row = SGActionRow(names[i], nil, ^{
            NSMutableArray *selected = [[prefs stringArrayForKey:SGChatGPTExcludedLanguagesKey] mutableCopy] ?: [NSMutableArray array];
            if ([selected containsObject:code]) [selected removeObject:code]; else [selected addObject:code];
            [prefs setObject:selected forKey:SGChatGPTExcludedLanguagesKey];
        });
        row.checked = ^BOOL{ return [[prefs stringArrayForKey:SGChatGPTExcludedLanguagesKey] containsObject:code]; };
        [rows addObject:row];
    }
    SGModRow *threshold = SGSliderRow(SGL(@"Dominant language threshold"), nil, .50, 1, .05, ^double{
        return [prefs doubleForKey:SGChatGPTExcludedLanguageThresholdKey] ?: .75;
    }, ^(double value) {
        [prefs setDouble:value forKey:SGChatGPTExcludedLanguageThresholdKey];
    }, ^NSString *(double value) { return [NSString stringWithFormat:SGL(@"%.0f%%"), value * 100]; });
    return [[SGModPage alloc] initWithTitle:SGL(@"Exclude languages") intro:SGL(@"Do not automatically translate songs mostly in selected languages. Manual translation still works.")
        sections:@[SGSection(nil, @[SGSwitchRow(SGL(@"Skip automatic translation"), SGL(@"Keep selections when disabled"), SGChatGPTExclusionEnabledKey)]),
                   SGSection(nil, rows), SGSection(nil, @[threshold])] footer:nil];
}

void SGChatGPTPresentResult(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(title) message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [presenter presentViewController:alert animated:YES completion:nil];
}

void SGChatGPTConfirmRetranslation(UIViewController *presenter, dispatch_block_t start) {
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Retranslate with the current prompt?")
        message:SGChatGPTSaveEnabled() ? SGL(@"The saved translation is replaced when the new translation succeeds.") : nil
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Retranslate with ChatGPT") style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) { start(); }]];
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
    BOOL _previewing;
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
    if (_previewing) return;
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
    NSArray<NSDictionary *> *catalog = account.models;
    NSString *selected = [prefs stringForKey:SGChatGPTModelKey];
    NSDictionary *current = SGChatGPTModel(catalog, selected);
    if (catalog.count && account.planGranted) {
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
    if (efforts.count) {
        NSMutableArray *labels = [NSMutableArray arrayWithObject:@"Automatic"];
        for (NSString *effort in efforts) [labels addObject:reasoningName(effort)];
        [configuration addObject:SGMenuRow(@"Reasoning effort", labels, ^{ return reasoningName([prefs stringForKey:SGChatGPTEffortKey]); },
            ^(NSInteger index) {
            if (index == 0) [prefs removeObjectForKey:SGChatGPTEffortKey];
            else if (index > 0 && index <= (NSInteger)efforts.count) [prefs setObject:efforts[index - 1] forKey:SGChatGPTEffortKey];
        })];
    }
    [configuration addObject:SGLyricsTranslationLanguageRow()];
    [configuration addObject:SGActionRow(@"Custom translation prompt", nil, ^{ SGOpenChatGPTPromptEditor(); })];
    if (account.planGranted && !account.limited && !_previewing) {
        [configuration addObject:SGActionRow(@"Test prompt", @"Translate a short original sample using the saved prompt", ^{ [weakSelf preview]; })];
    }
    if (_previewing) [configuration addObject:SGActionRow(@"Cancel translation", nil, ^{ SGChatGPTCancelTranslation(nil); })];
    [configuration addObject:SGSwitchRow(@"Full song context", @"Include the entire original song in each request", SGChatGPTFullContextKey)];
    SGModRow *autoPlay = SGSwitchRow(@"Translate automatically", @"Send eligible lyrics when playback starts", SGChatGPTAutoKey);
    autoPlay.defaultOn = YES;
    SGModRow *wifi = SGOptionRow(@"Auto-translate on Wi-Fi only",nil,SGRemakeWiFiKey);
    autoPlay.changed = wifi.changed = ^(BOOL on) { SGRemakeCheck(); SGChatGPTResumePlayerJobs(); };
    [configuration addObjectsFromArray:@[autoPlay,wifi,
        SGActionRow(@"Prompt collection",nil,^{ SGRemakePrompts(); }),
        SGActionRow(@"Automatic lyrics backup",nil,^{ SGRemakeBackupSettings(); })]];
    [configuration addObject:SGSwitchRow(SGL(@"Prefer my AI translations"), SGL(@"Do not treat the lyrics provider's translation as an AI translation"), SGChatGPTPreferAIKey)];
    [configuration addObject:SGSwitchRow(SGL(@"Automatically fill missing lines"), SGL(@"Only resend IDs without content"), SGChatGPTRepairKey)];
    [configuration addObject:SGSwitchRow(SGL(@"Translate backing vocals"), SGL(@"Send backing vocals separately with their own IDs and timings"), SGChatGPTBackingKey)];
    SGModRow *excluded = SGPageRow(SGL(@"Exclude languages"), ^UIViewController *{ return excludedLanguagesPage(); });
    excluded.value = ^NSString *{
        NSUInteger count = [prefs stringArrayForKey:SGChatGPTExcludedLanguagesKey].count;
        return SGFlag(SGChatGPTExclusionEnabledKey, YES) && count ? [NSString stringWithFormat:@"%lu", (unsigned long)count] : SGL(@"Off");
    };
    [configuration addObject:excluded];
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
