#import "Shared/Lyrics/Lyrics.h"
// Drag the three texts into display order. Size is set separately for each text.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "LyricsText.h"

@interface SGRLyricsTextPage : SGPage
@end

@implementation SGRLyricsTextPage {
    NSMutableArray<NSNumber *> *_order;
    UIView *_footer;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Display order");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _order = [SGRLyricsTextOrder() mutableCopy];
    self.tableView.editing = YES;
    _footer = SGNote(@"Pronunciation and translation are turned on from the button in the lyrics' corner.");
    self.tableView.tableFooterView = _footer;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _footer, 16, 24);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_order.count;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return SGSectionHeader(table, SGL(@"Top to bottom"));
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return SGSectionHeaderHeight();
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"text");
    SGRLyricsText text = _order[(NSUInteger)path.row].integerValue;
    NSString *symbol = text == SGRLyricsTextLyrics ? @"music.mic" : text == SGRLyricsTextPronunciation ? @"character.phonetic" : @"character.bubble";
    SGFillCell(cell, SGRLyricsTextName(text), nil, nil, symbol);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
    return YES;
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    return YES;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path {
    return NO;
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSNumber *text = _order[(NSUInteger)from.row];
    [_order removeObjectAtIndex:(NSUInteger)from.row];
    [_order insertObject:text atIndex:(NSUInteger)to.row];
    SGRSetLyricsTextOrder(_order);
    [table reloadData];   // the sizes under the names have all moved
}

@end

static NSString *sizeKey(SGRLyricsText text) {
    return text == SGRLyricsTextLyrics ? @"spotifyglass.redesign.lyrics.originalScale" :
        @"spotifyglass.redesign.lyrics.translationScale";
}

CGFloat SGRLyricsTextScale(SGRLyricsText text) {
    NSNumber *value = [NSUserDefaults.standardUserDefaults objectForKey:sizeKey(text)];
    return [value isKindOfClass:NSNumber.class] && value.doubleValue >= 0.65 && value.doubleValue <= 1.5 ?
        value.doubleValue : 1;
}

static SGModRow *sizeRow(NSString *title, SGRLyricsText text) {
    return SGSliderRow(title, nil, 0.65, 1.5, 0.05, ^double{ return SGRLyricsTextScale(text); },
        ^(double value) {
            [NSUserDefaults.standardUserDefaults setDouble:value forKey:sizeKey(text)];
            [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil];
        }, ^NSString *(double value) {
            return [NSString stringWithFormat:SGL(@"%.0f%%"), value * 100];
        });
}

SGModSection *SGRLyricsTextSection(void) {
    SGModRow *order = SGPageRow(SGL(@"Display order"), ^UIViewController *{ return [SGRLyricsTextPage new]; });
    SGModRow *reset = SGActionRow(SGL(@"Default"), SGL(@"Reset original and translation sizes"), ^{
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        [prefs removeObjectForKey:sizeKey(SGRLyricsTextLyrics)];
        [prefs removeObjectForKey:sizeKey(SGRLyricsTextTranslation)];
        [prefs removeObjectForKey:@"spotifyglass.lyrics.backingTranslationScale"];
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil];
    });
    SGModRow *backing = SGSwitchRow(SGL(@"Show backing vocal translations"), nil, @"spotifyglass.lyrics.showBackingTranslation");
    backing.changed = ^(BOOL on) { (void)on; [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil]; };
    SGModRow *light = SGOptionRow(@"Translation sweep", @"Follow the phrase in word-synced lyrics", @"synatify.lyrics.translationSweep");
    light.changed = backing.changed;
    SGModRow *popup = SGOptionRow(@"Show translation on cue", @"Expand below each line as it is sung", @"synatify.lyrics.translationOnCue");
    popup.changed = backing.changed;
    SGModRow *size = SGSliderRow(SGL(@"Backing translation size"), SGL(@"Relative to main translation size"), .65, 1.5, .05,
      ^double{ NSNumber *n = [NSUserDefaults.standardUserDefaults objectForKey:@"spotifyglass.lyrics.backingTranslationScale"]; return n ? n.doubleValue : .85; },
      ^(double value){ [NSUserDefaults.standardUserDefaults setDouble:value forKey:@"spotifyglass.lyrics.backingTranslationScale"];
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil]; },
      ^NSString *(double value){ return [NSString stringWithFormat:SGL(@"%.0f%%"), value * 100]; });
    SGModRow *tint = SGPickRow(@"Translation color",nil,@"synatify.lyrics.tint",@[@"White",@"Yellow",@"Mint",@"Pink",@"Teal"],0);
    tint.chosen = ^(NSInteger index){ [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil]; };
    SGModRow *focus = SGOptionRow(@"Focused reading", @"Dim surrounding lines without blurring them", @"synatify.focus");
    focus.changed = backing.changed;
    return SGSection(SGL(@"Lyric text size"), @[order, tint, focus, sizeRow(SGL(@"Original lyrics size"), SGRLyricsTextLyrics),
        sizeRow(SGL(@"Translation size"), SGRLyricsTextTranslation), backing, size, popup, light, reset]);
}
