#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "SGChatGPTPronouns.h"
#import "SGChatGPTTranslation.h"
#import "LyricsTranslation.h"

NSString *const SGChatGPTResearchVoicesKey = @"spotifyglass.lyrics.chatgpt-account.researchVoices";

static NSString *preference(NSString *track) {
    return [@"spotifyglass.lyrics.pronouns." stringByAppendingString:track ?: @""];
}

NSDictionary *SGChatGPTPronounRules(NSString *track) {
    return track.length ? [NSUserDefaults.standardUserDefaults dictionaryForKey:preference(track)] ?: @{} : @{};
}

static NSDictionary *pair(NSString *speaker, NSString *listener) {
    return @{@"speaker": speaker, @"listener": listener};
}

static void save(NSString *track, NSDictionary *rules) {
    if (rules.count) [NSUserDefaults.standardUserDefaults setObject:rules forKey:preference(track)];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:preference(track)];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:track];
}

NSDictionary *SGChatGPTLineVoices(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    NSMutableDictionary *voices = [NSMutableDictionary dictionary];
    NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSet];
    NSDictionary *rules = SGChatGPTPronounRules(track);
    NSString *lyricsHash = SGChatGPTLyricsHash(lines);
    BOOL useEdits = lyricsHash && [rules[@"lyricsHash"] isEqual:lyricsHash];
    [lines enumerateObjectsUsingBlock:^(SGKaraokeLine *line, NSUInteger index, BOOL *stop) {
        NSString *key = [NSString stringWithFormat:@"%lu", (unsigned long)(index + 1)];
        NSString *explicit = useEdits ? rules[@"lines"][key] : nil;
        if (line.voice.length) [names addObject:line.voice];
        if (explicit) { voices[key] = explicit; return; }
        NSUInteger role = line.voice.length ? [names indexOfObject:line.voice] : NSNotFound;
        if (role == 0) voices[key] = @"A";
        if (role == 1) voices[key] = @"B";
    }];
    return voices;
}

static NSString *field(UIAlertController *alert, NSUInteger index) {
    NSString *value = [alert.textFields[index].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return value.length <= 48 ? value : nil;
}

// The selection is keyed by lyric line, not time alone: untimed lyrics and simultaneous lines can share a timestamp.
static NSDictionary *ranges(NSString *value, NSUInteger count) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *entry in [value componentsSeparatedByString:@","]) {
        NSString *trimmed = [entry stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!trimmed.length) continue;
        NSScanner *scanner = [NSScanner scannerWithString:trimmed];
        NSInteger start = 0, end = 0;
        if (![scanner scanInteger:&start]) return nil;
        if ([scanner scanString:@"-" intoString:NULL]) {
            if (![scanner scanInteger:&end]) return nil;
        } else end = start;
        if (![scanner scanString:@":" intoString:NULL] || start < 1 || end < start || (NSUInteger)end > count) return nil;
        NSString *role = [[trimmed substringFromIndex:scanner.scanLocation] uppercaseString];
        if (![@[@"A", @"B", @"AB"] containsObject:role]) return nil;
        for (NSInteger line = start; line <= end; line++) {
            NSString *key = [NSString stringWithFormat:@"%ld", (long)line];
            if (result[key]) return nil;
            result[key] = role;
        }
    }
    return result;
}

static void editRules(UIViewController *presenter, NSString *track, NSArray<SGKaraokeLine *> *lines, BOOL duet) {
    NSDictionary *current = SGChatGPTPronounRules(track);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(duet ? @"Duet pronouns" : @"Custom pronouns")
        message:duet ? SGL(@"Optional line assignments: 1-8:A,9-16:B,17:AB") : nil preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels = duet ? @[@"Voice A says I as", @"Voice A calls the listener", @"Voice B says I as",
        @"Voice B calls the listener", @"Both voices say I as", @"Both voices call the listener", @"Line assignments"] :
        @[@"Singer says I as", @"Calls the listener"];
    NSArray *defaults = duet ? @[current[@"A"][@"speaker"] ?: @"Anh", current[@"A"][@"listener"] ?: @"Em",
        current[@"B"][@"speaker"] ?: @"Em", current[@"B"][@"listener"] ?: @"Anh",
        current[@"AB"][@"speaker"] ?: @"", current[@"AB"][@"listener"] ?: @"", current[@"rangeText"] ?: @""] :
        @[current[@"default"][@"speaker"] ?: @"", current[@"default"][@"listener"] ?: @""];
    for (NSUInteger i = 0; i < labels.count; i++) {
        [alert addTextFieldWithConfigurationHandler:^(UITextField *text) {
            text.placeholder = SGL(labels[i]);
            text.text = defaults[i];
        }];
    }
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak UIViewController *weakPresenter = presenter;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        UIAlertController *alert = weakAlert;
        if (!alert) return;
        NSMutableDictionary *rules = [NSMutableDictionary dictionary];
        NSString *a = field(alert, 0), *b = field(alert, 1);
        if (a.length && b.length && !duet) { save(track, @{@"default": pair(a, b)}); return; }
        if (a.length && b.length && duet) {
            NSString *c = field(alert, 2), *d = field(alert, 3), *e = field(alert, 4), *f = field(alert, 5);
            NSString *range = alert.textFields[6].text;
            NSDictionary *overrides = range.length <= 2000 ? ranges(range, lines.count) : nil;
            if (c.length && d.length && e && f && (e.length == 0) == (f.length == 0) && overrides) {
                rules[@"A"] = pair(a, b);
                rules[@"B"] = pair(c, d);
                if (e.length) rules[@"AB"] = pair(e, f);
                if (overrides.count) {
                    rules[@"lines"] = overrides;
                    rules[@"rangeText"] = range;
                    rules[@"lyricsHash"] = SGChatGPTLyricsHash(lines);
                }
                save(track, rules);
                return;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *error = [UIAlertController alertControllerWithTitle:SGL(@"Pronouns could not be saved")
                message:SGL(@"Enter both pronouns and valid, non-overlapping line ranges.") preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
            [weakPresenter presentViewController:error animated:YES completion:nil];
        });
    }]];
    SGPresentDark(alert);
    [presenter presentViewController:alert animated:YES completion:nil];
}

UIMenu *SGChatGPTPronounMenu(UIViewController *presenter, NSString *track, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !lines.count) return nil;
    NSDictionary *saved = SGChatGPTPronounRules(track);
    NSMutableArray *actions = [NSMutableArray array];
    NSArray *presets = @[@[@"Follow custom prompt", @{}], @[@"Anh → Em", @{@"default": pair(@"anh", @"em")}],
        @[@"Em → Anh", @{@"default": pair(@"em", @"anh")}], @[@"Tôi → Cậu", @{@"default": pair(@"tôi", @"cậu")}]];
    for (NSArray *preset in presets) {
        UIAction *action = [UIAction actionWithTitle:SGL(preset[0]) image:nil identifier:nil
            handler:^(__unused UIAction *item) { save(track, preset[1]); }];
        action.state = [saved isEqual:preset[1]] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    __weak UIViewController *weakPresenter = presenter;
    for (NSNumber *duet in @[@NO, @YES]) {
        [actions addObject:[UIAction actionWithTitle:SGL(duet.boolValue ? @"Duet pronouns" : @"Custom pronouns") image:nil identifier:nil
            handler:^(__unused UIAction *action) { editRules(weakPresenter ?: SGTopController(), track, lines, duet.boolValue); }]];
    }
    return [UIMenu menuWithTitle:SGL(@"Pronouns") image:[UIImage systemImageNamed:@"person.2"] identifier:nil options:0 children:actions];
}
