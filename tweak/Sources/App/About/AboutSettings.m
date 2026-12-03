#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "About.h"
#import "App/Onboarding/Onboarding.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Lossless/LosslessQuality.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"

NSString *const SGSynaVersion = @"1.0.0 syna beta 1";

// Every key of the mod's is under one prefix, so a reset is a sweep of the defaults with the stock
// marker of SGPrefs.h left behind; the hooks read them at launch, so it ends in a restart.
static void resetAll(void) {
    // Spotify's own settings that AutoMix and Lossless changed go back first, while the keys that hold them are there.
    SGAutoMixApply(NO);
    SGLosslessLowerQuality(NO);
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSUInteger removed = 0;
    for (NSString *key in [store persistentDomainForName:NSBundle.mainBundle.bundleIdentifier].allKeys) {
        if (![key hasPrefix:@"spotifyglass."]) continue;
        [store removeObjectForKey:key];
        removed++;
    }
    [store setBool:YES forKey:SGKeyStock];
    SGLog(@"reset: removed %lu keys", (unsigned long)removed);
    SGRestartSpotify();
}

static void confirmReset(void) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Đặt lại tất cả cài đặt?"
                                                                  message:@"Đặt lại các tùy chọn của syna.lol và khởi động lại Spotify. Cài đặt Spotify của bạn được giữ lại."
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đặt lại và khởi động lại" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { resetAll(); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

// Reset all leaves the Keychain alone, so a key outlives a reset; this takes every item Vitrine keeps there.
static void confirmClearKeychain(void) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Xóa dữ liệu Keychain?"
                                                                  message:@"Xóa khóa Gemini, khóa API tương thích OpenAI, khóa Anthropic, địa chỉ máy chủ tương thích OpenAI và khóa Spicy Lyrics khỏi iPhone này. Các cài đặt khác được giữ lại."
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Xóa dữ liệu Keychain" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SGAIForgetKeys();
        SGSpicyLyricsForgetKey();
        SGLog(@"reset: keychain cleared");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

static SGModRow *withSymbol(SGModRow *row, NSString *symbol) {
    row.symbol = symbol;
    return row;
}

UIViewController *SGAboutPage(void) {
    SGModRow *reset = withSymbol(SGActionRow(@"Reset all settings", nil, ^{ confirmReset(); }), @"trash");
    reset.color = SGRed();
    SGModRow *clearKeys = withSymbol(SGActionRow(@"Clear Keychain", nil, ^{ confirmClearKeychain(); }), @"key");
    clearKeys.color = SGRed();
    SGModRow *developer = withSymbol(SGLinkRow(@"Nhà phát triển", @"Tuan Pham Van", @"https://syna.lol"), @"person.crop.circle");
    SGModRow *instagram = withSymbol(SGLinkRow(@"Instagram", @"@sexybabymoney",
        @"https://www.instagram.com/sexybabymoney?avpt=NGVtNHhuZ3oxb3Yw&utm_source=qr"), @"camera");
    NSMutableArray<SGModRow *> *build = [NSMutableArray arrayWithArray:@[
        SGStatRow(@"Phiên bản", ^NSString *{ return SGSynaVersion; }),
        SGStatRow(@"Phiên bản Spotify", ^NSString *{ return SGSpotifyVersion(); }),
        SGStatRow(@"Chứng chỉ", ^NSString *{ return SGSigningCertificateName() ?: @"Không đọc được hồ sơ ký"; }),
    ]];
    SGModRow *signedUntil = SGSigningExpiryRow();
    if (signedUntil) [build addObject:signedUntil];
    return [[SGModPage alloc] initWithTitle:@"Giới thiệu bản mod" intro:nil sections:@[
        SGSection(@"Thông tin nhà phát triển", @[developer, instagram]),
        SGSection(nil, build),
        SGSection(nil, @[withSymbol(SGPageRow(@"Giấy phép phần mềm", ^UIViewController *{ return SGLicensesPage(); }), @"doc.text")]),
        SGSection(nil, @[
            withSymbol(SGActionRow(@"Export settings", nil, ^{ SGExportSettings(); }), @"square.and.arrow.up"),
            withSymbol(SGActionRow(@"Import settings", nil, ^{ SGImportSettings(); }), @"square.and.arrow.down"),
            withSymbol(SGActionRow(@"Share diagnostics", @"For a bug report: versions, ad counts, this launch's log and Spotify's config. Song names can show.",
                                   ^{ SGShareDiagnostics(); }), @"stethoscope"),
        ]),
        SGSection(nil, @[clearKeys, reset]),
    ] footer:nil];
}
