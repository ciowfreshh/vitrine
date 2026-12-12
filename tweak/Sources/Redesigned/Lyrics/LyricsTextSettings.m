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
    self.title = @"Thứ tự hiển thị";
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
    return SGSectionHeader(table, @"Từ trên xuống dưới");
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
            [NSNotificationCenter.defaultCenter postNotificationName:SGRLyricsTextDidChangeNotification object:nil];
        }, ^NSString *(double value) {
            return [NSString stringWithFormat:@"%.0f%%", value * 100];
        });
}

SGModSection *SGRLyricsTextSection(void) {
    SGModRow *order = SGPageRow(@"Thứ tự hiển thị", ^UIViewController *{ return [SGRLyricsTextPage new]; });
    SGModRow *reset = SGActionRow(@"Mặc định", @"Đặt lại cỡ lời gốc và bản dịch", ^{
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        [prefs removeObjectForKey:sizeKey(SGRLyricsTextLyrics)];
        [prefs removeObjectForKey:sizeKey(SGRLyricsTextTranslation)];
        [prefs removeObjectForKey:@"spotifyglass.redesign.lyrics.backingTranslationScale"];
        [NSNotificationCenter.defaultCenter postNotificationName:SGRLyricsTextDidChangeNotification object:nil];
    });
    SGModRow *backing = SGSwitchRow(@"Hiện bản dịch lời bè", nil, @"spotifyglass.redesign.lyrics.showBackingTranslation");
    backing.changed = ^(BOOL on) { (void)on; [NSNotificationCenter.defaultCenter postNotificationName:SGRLyricsTextDidChangeNotification object:nil]; };
    SGModRow *size = SGSliderRow(@"Cỡ bản dịch lời bè", @"So với cỡ bản dịch chính", .65, 1.5, .05,
      ^double{ NSNumber *n = [NSUserDefaults.standardUserDefaults objectForKey:@"spotifyglass.redesign.lyrics.backingTranslationScale"]; return n ? n.doubleValue : .85; },
      ^(double value){ [NSUserDefaults.standardUserDefaults setDouble:value forKey:@"spotifyglass.redesign.lyrics.backingTranslationScale"];
        [NSNotificationCenter.defaultCenter postNotificationName:SGRLyricsTextDidChangeNotification object:nil]; },
      ^NSString *(double value){ return [NSString stringWithFormat:@"%.0f%%", value * 100]; });
    return SGSection(@"Chữ lời bài hát", @[order, sizeRow(@"Cỡ lời gốc", SGRLyricsTextLyrics),
        sizeRow(@"Cỡ bản dịch", SGRLyricsTextTranslation), backing, size, reset]);
}
