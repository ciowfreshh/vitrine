#import "Settings/SGModPage.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGLastTrack.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Redesigned/Kit/SGRPalette.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "SGRShareLyrics.h"

// Snapshot text, track and artwork identity together. A skip cannot relabel a card.
@interface SGRCitationPage : UITableViewController
@property(nonatomic, copy) NSString *song, *artist, *uri;
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *verses;
@property(nonatomic, strong) NSMutableIndexSet *selection;
@property(nonatomic, strong) UIImage *cover;
@property(nonatomic, strong) UIColor *tone;
@property(nonatomic, strong) UIImageView *preview;
@property(nonatomic, strong) UISegmentedControl *language, *ratio;
@property(nonatomic) NSUInteger theme;
@end

@implementation SGRCitationPage
- (NSArray<UIColor *> *)palette {
    return @[_tone ?: SGColorRGB(0x473661), SGColorRGB(0x142d44), SGColorRGB(0x175044),
             SGColorRGB(0x762f48), SGColorRGB(0x232327)];
}
- (void)useImage:(UIImage *)image {
    if (!image) return;
    _cover = image;
    [self renderCard];
    __weak typeof(self) weak = self;
    [SGRPalette paletteForImage:image request:(SGRPaletteRequest){.mainColor=YES} completion:^(SGRPalette *colors) {
        weak.tone = colors.fieldColor;
        [weak renderCard];
    }];
}
- (void)closePage { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)changeColor { _theme = (_theme+1) % self.palette.count; [self renderCard]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = SGL(@"Lyric card");
    self.tableView.backgroundColor = UIColor.systemBackgroundColor;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(closePage)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(sendCard)];
    _preview = [UIImageView new];
    _preview.contentMode = UIViewContentModeScaleAspectFit;
    _preview.accessibilityLabel = SGL(@"Lyric card");
    _preview.isAccessibilityElement = YES;
    [_preview.heightAnchor constraintEqualToConstant:222].active = YES;
    BOOL translated = NO;
    for (NSArray *row in _verses) if ([row[1] length]) { translated = YES; break; }
    _language = [[UISegmentedControl alloc] initWithItems:@[SGL(@"Original"), SGL(@"Translation")]];
    _language.selectedSegmentIndex = 0;
    _language.enabled = translated;
    [_language addTarget:self action:@selector(languageChanged) forControlEvents:UIControlEventValueChanged];
    _ratio = [[UISegmentedControl alloc] initWithItems:@[@"1:1", @"4:5", @"9:16"]];
    _ratio.selectedSegmentIndex = 1;
    [_ratio addTarget:self action:@selector(renderCard) forControlEvents:UIControlEventValueChanged];
    UIButton *color = [UIButton buttonWithType:UIButtonTypeSystem];
    [color setTitle:SGL(@"Change color") forState:UIControlStateNormal];
    [color addTarget:self action:@selector(changeColor) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[_ratio,color]];
    tools.spacing = 14;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[_preview,tools,_language]];
    head.axis = UILayoutConstraintAxisVertical;
    head.spacing = 10;
    head.layoutMarginsRelativeArrangement = YES;
    head.layoutMargins = UIEdgeInsetsMake(6,20,8,20);
    head.frame = CGRectMake(0,0,self.tableView.bounds.size.width,326);
    self.tableView.tableHeaderView = head;
    [self renderCard];
    NSString *uri = nil;
    UIImage *image = SGRNowPlayingArtwork(&uri, NULL);
    if (image && [uri isEqual:_uri]) [self useImage:image];
    else {
        SGShownTrack *shown = SGShownTrackNow();
        if ([shown.uri isEqual:_uri]) {
            __weak typeof(self) weak = self;
            SGShownTrackArtwork(shown, ^(UIImage *art) { [weak useImage:art]; });
        }
    }
}
- (NSString *)verse:(NSUInteger)i { return _verses[i][_language.selectedSegmentIndex == 1 ? 1 : 0]; }
- (void)languageChanged {
    for (NSUInteger i = 0; i < _verses.count; i++)
        if (![self verse:i].length) [_selection removeIndex:i];
    [self.tableView reloadData];
    [self renderCard];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return _verses.count; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return SGL(@"Select up to six lines"); }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"verse"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"verse"];
    NSString *line = [self verse:path.row];
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    content.text = line.length ? line : @"—";
    content.textProperties.numberOfLines = 0;
    content.textProperties.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    BOOL picked = [_selection containsIndex:path.row];
    content.textProperties.color = picked ? UIColor.whiteColor : UIColor.secondaryLabelColor;
    cell.contentConfiguration = content;
    cell.accessoryType = picked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = UIColor.whiteColor;
    cell.backgroundColor = picked ? self.palette[_theme] : UIColor.clearColor;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:NO];
    if (![self verse:path.row].length) return;
    if ([_selection containsIndex:path.row]) [_selection removeIndex:path.row];
    else if (_selection.count < 6) [_selection addIndex:path.row];
    else return;
    [self renderCard];
}
- (void)renderCard {
    if (!_preview) return;
    NSMutableArray *parts = [NSMutableArray array];
    [_selection enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [parts addObject:[self verse:i]]; }];
    NSString *text = [parts componentsJoinedByString:@"\n"];
    CGFloat h = _ratio.selectedSegmentIndex == 0 ? 1080 : (_ratio.selectedSegmentIndex == 1 ? 1350 : 1920);
    UIColor *color = self.palette[_theme];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    UIImage *cover = _cover ?: SGPlaceholderArtwork(color);
    if (!text.length) text = SGL(@"Choose lyrics below");
    CGRect body = CGRectMake(76, 288, 928, h-462);
    NSDictionary *style = nil;
    CGFloat height = 0;
    for (NSInteger size=80; size>=36; size-=2) {
        style = @{NSFontAttributeName:[UIFont systemFontOfSize:size weight:UIFontWeightBold], NSForegroundColorAttributeName:UIColor.whiteColor};
        height = ceil([text boundingRectWithSize:CGSizeMake(body.size.width,CGFLOAT_MAX)
            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading attributes:style context:nil].size.height);
        if (height <= body.size.height) break;
    }
    BOOL fits = height <= body.size.height;
    if (!fits) text = SGL(@"Choose fewer lines or a taller card.");
    self.navigationItem.rightBarButtonItem.enabled = fits && parts.count > 0;
    _preview.accessibilityValue = text;
    _preview.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1080,h) format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill]; UIRectFill(CGRectMake(0,0,1080,h));
        CGRect thumb = CGRectMake(76,78,148,148);
        CGContextSaveGState(ctx.CGContext);
        [[UIBezierPath bezierPathWithRoundedRect:thumb cornerRadius:24] addClip];
        [cover drawInRect:thumb];
        CGContextRestoreGState(ctx.CGContext);
        NSMutableParagraphStyle *clip = [NSMutableParagraphStyle new]; clip.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.song drawInRect:CGRectMake(256,100,748,60) withAttributes:@{NSParagraphStyleAttributeName:clip, NSFontAttributeName:[UIFont boldSystemFontOfSize:46], NSForegroundColorAttributeName:UIColor.whiteColor}];
        [self.artist drawInRect:CGRectMake(256,166,748,50) withAttributes:@{NSParagraphStyleAttributeName:clip, NSFontAttributeName:[UIFont systemFontOfSize:38], NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:0.8]}];
        [text drawWithRect:CGRectOffset(body,0,MAX(0,(body.size.height-height)*0.5)) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading attributes:style context:nil];
        [@"Synatify" drawAtPoint:CGPointMake(76,h-117) withAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:42 weight:UIFontWeightHeavy],NSForegroundColorAttributeName:UIColor.whiteColor}];
    }];
    [self.tableView reloadData];
}
- (void)sendCard {
    if (!self.navigationItem.rightBarButtonItem.enabled || !_preview.image) return;
    NSMutableArray *items = [NSMutableArray arrayWithObject:_preview.image];
    if ([_uri hasPrefix:@"spotify:track:"]) {
        NSString *identifier = [_uri substringFromIndex:@"spotify:track:".length];
        if (identifier.length == 22 && [identifier rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet.invertedSet].location == NSNotFound)
            [items addObject:[NSURL URLWithString:[@"https://open.spotify.com/track/" stringByAppendingString:identifier]]];
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    SGPresentDark(activity);
    [self presentViewController:activity animated:YES completion:nil];
}
@end

void SGRShowLyricCard(UIViewController *host, NSString *uri, NSUInteger selected) {
    SPTPlayerTrack *track = SGPlayerState().track;
    if (!host.viewIfLoaded.window || host.presentedViewController || ![SGURIString(track.URI) isEqual:uri]) return;
    NSArray<SGKaraokeLine *> *lines = SGPresentationLyrics(SGKaraokePlayingTrack());
    SGRCitationPage *page = [SGRCitationPage new];
    page.uri = uri;
    page.song = track.trackTitle ?: @"";
    page.artist = track.artistName ?: @"";
    page.selection = [NSMutableIndexSet indexSet];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i=0; i<lines.count; ++i) {
        NSString *text = [SGKaraokeLineText(lines[i]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) continue;
        if (i == selected) [page.selection addIndex:rows.count];
        [rows addObject:@[text, lines[i].translation ?: @""]];
    }
    if (!rows.count) return;
    page.verses = rows;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    SGPresentDark(nav);
    [host presentViewController:nav animated:YES completion:nil];
}
