// The AutoMix page (App/ModSettings.x links it from the root, under either look): the switch, then the style and
// the blend length, which read Spotify's own settings and gray out while the switch is off.
// It has no restart note: Spotify's player takes a new setting at the next track change.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGAutoMixAudioProbe.h"
#import "AutoMix.h"

// Spotify's own crossfade slider (Settings > Playback) runs from 0, which is off and is the switch here, to 12 s.
static const double kShortest = 1, kLongest = 12;

UIViewController *SGAutoMixSettingsPage(void) {
    SGModRow *toggle = SGOptionRow(@"AutoMix", nil, SGKeyAutoMix);
    toggle.changed = ^(BOOL on) { SGAutoMixApply(on); };

    NSArray<NSString *> *styles = @[@"Beat-matched", @"Crossfade"];
    SGModRow *style = SGMenuRow(@"Style", styles, ^NSString *{ return styles[(NSUInteger)SGAutoMixCurrentStyle()]; },
                                ^(NSInteger index) { SGAutoMixSetStyle(index); });
    style.waitsOn = SGKeyAutoMix;

    SGModRow *blend = SGSliderRow(@"Blend length", nil, kShortest, kLongest, 1,
        ^double {
            SGTransitionSettings s;
            return SGTransitionSettingsKept(&s) ? MAX(kShortest, MIN(kLongest, s.milliseconds / 1000.0)) : 5;
        },
        ^(double value) { SGAutoMixSetSeconds(lround(value)); },
        ^NSString *(double value) { return [NSString stringWithFormat:SGL(@"%ld s"), lround(value)]; });
    blend.waitsOn = SGKeyAutoMix;

    NSString *note = SGAutoMixAccountAllows() ? nil : SGL(@"AutoMix needs Premium, or Spoof Premium under Premium, ads & privacy.");
    SGModRow *measure = SGActionRow(@"Start AutoMix test",
        @"Play Liked Songs on this iPhone and let two tracks change naturally.", ^{
        SGAutoMixTestStart();
        UIViewController *presenter = SGTopController();
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"AutoMix test is running")
            message:SGL(@"Return here after two transitions to copy the report. The test stops after six minutes.")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [presenter presentViewController:alert animated:YES completion:nil];
    });
    SGModRow *copy = SGActionRow(@"Stop test and copy report", nil, ^{
        NSString *report = SGAutoMixTestEnd();
        if (report) UIPasteboard.generalPasteboard.string = report;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(report ? @"AutoMix report copied" : @"Start an AutoMix test first")
            message:report ? SGL(@"Paste the report into the conversation. It contains timing and audio input counts.") : nil
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    return [[SGModPage alloc] initWithTitle:SGL(@"AutoMix") intro:nil sections:@[
        SGNotedSection(nil, @[toggle, style, blend], note),
        SGSection(@"AutoMix diagnostics", @[measure, copy]),
    ] footer:nil];
}
