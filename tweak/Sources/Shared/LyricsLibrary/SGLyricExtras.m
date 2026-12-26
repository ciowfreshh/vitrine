#import "SGLyricExtras.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/LyricsLibrary/SGLibraryStore.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/Navigation/Links.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"

static void presentPage(UIViewController *page) {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    SGPresentDark(nav);
    [SGTopController() presentViewController:nav animated:YES completion:nil];
}
static void openMoment(NSString *track, NSInteger ms) {
    if (!SGPersonalValidTrack(track)) return;
    if ([track isEqual:SGPersonalTrack(SGKaraokePlayingTrack())] && ms >= 0) { SGKaraokeSeek(ms); return; }
    if ([track hasPrefix:@"spotify:local:"]) {
        SGShowNotice(SGTopController(),SGL(@"Saved lyrics"),SGL(@"Open the local song first, then tap this result again."));
        return;
    }
    if (!SGOpenSpotifyURI([NSURL URLWithString:[@"spotify:track:" stringByAppendingString:track]])) {
        SGShowNotice(SGTopController(),SGL(@"Saved lyrics"),SGL(@"Spotify could not open this track."));
    }
}

@interface SGMomentList : UITableViewController <UISearchResultsUpdating>
@property(nonatomic,strong) UISearchController *finder;
@property(nonatomic,copy) NSArray *hits;
@property(nonatomic) BOOL scanning;
@property(atomic) NSUInteger generation;
@end
static NSString *fold(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return @"";
    NSString *plain=[text stringByFoldingWithOptions:NSDiacriticInsensitiveSearch|NSCaseInsensitiveSearch|NSWidthInsensitiveSearch locale:nil];
    return [plain.lowercaseString stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}
static NSString *excerpt(NSString *s, NSString *q) {
    if (![s isKindOfClass:NSString.class] || ![fold(s) containsString:q]) return nil;
    return s.length>240 ? [s substringToIndex:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,240)].length] : s;
}
static void match(NSMutableArray *hits,NSString *q,NSString *track,NSString *title,NSString *artist, NSString *words,NSString *translation,NSInteger t) {
    NSString *text=excerpt(words,q) ?: excerpt(translation,q);
    if (!text || !SGPersonalValidTrack(track)) return;
    NSString *stamp=t<0?@"":[NSString stringWithFormat:@"  %ld:%02ld",(long)t/60000,(long)t/1000%60];
    [hits addObject:@{@"title":text,@"note":[NSString stringWithFormat:@"%@ · %@%@",title?:@"",artist?:@"",stamp],
                     @"track":track,@"time":@(t)}];
}

@implementation SGMomentList
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=80;
    self.finder=[[UISearchController alloc] initWithSearchResultsController:nil];
    _finder.obscuresBackgroundDuringPresentation=NO;
    _finder.searchResultsUpdater=self;
    _finder.searchBar.placeholder=SGL(@"Search saved lyrics");
    self.navigationItem.searchController=_finder;
    self.navigationItem.hidesSearchBarWhenScrolling=NO;
    self.definesPresentationContext=YES;
}
- (void)close { self.generation++; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed || !self.viewIfLoaded.window) self.generation++;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *q=fold([search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    NSUInteger gen=++self.generation;
    self.hits=nil;
    self.scanning=q.length>=2;
    [self.tableView reloadData];
    if (!_scanning) return;
    NSString *language=SGLyricsTranslationTarget();
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        if (weak.generation!=gen) return;
        NSMutableArray *items=[NSMutableArray array];
        for (NSDictionary *row in SGPersonalAll()) @autoreleasepool {
            if (weak.generation!=gen) return;
            if (items.count>=120) break;
            NSString *key=row[@"track"];
            SGLyricsResult *result=SGPersonalParse(row[@"text"],row[@"name"],NULL);
            NSDictionary *saved=SGLyricsSavedTranslationText(key,language);
            for (SGKaraokeLine *line in result.karaokeLines) {
                NSString *words=SGKaraokeLineText(line)?:@"";
                match(items,q,key,row[@"title"],row[@"artist"],words,line.translation?:saved[words],result.synced?line.start:-1);
                if (line.backing) match(items,q,key,row[@"title"],row[@"artist"],SGKaraokeLineText(line.backing),line.backing.translation,result.synced?line.backing.start:-1);
                if (items.count>=120) break;
            }
        }
        __block NSArray *songs;
        dispatch_sync(SGLibraryQueue(), ^{ songs=SGLibraryLocalStore().summaries; });
        for (NSDictionary *summary in songs) @autoreleasepool {
            if (weak.generation!=gen) return;
            if (items.count>=120) break;
            NSString *key=summary[@"trackId"];
            __block NSDictionary *record;
            dispatch_sync(SGLibraryQueue(), ^{ record=[SGLibraryLocalStore() track:key error:nil]; });
            NSDictionary *saved=SGLyricsSavedTranslationText(key,language);
            NSString *artist=[record[@"artists"] componentsJoinedByString:@", "];
            for (NSDictionary *line in record[@"lines"]) {
                NSString *words=line[@"text"];
                NSInteger t=[line[@"startMs"] isKindOfClass:NSNumber.class]?[line[@"startMs"] integerValue]:-1;
                match(items,q,key,record[@"title"],artist,words,saved[words]?:line[@"translation"],t);
                if (line[@"backingText"]) match(items,q,key,record[@"title"],artist,line[@"backingText"],line[@"backingTranslation"],t);
                if (items.count>=120) break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak.generation!=gen) return;
            weak.scanning=NO;
            weak.hits=items;
            [weak.tableView reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return _hits.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)section {
    if (_scanning) return SGL(@"Searching…");
    if (!_hits) return SGL(@"Enter at least two characters.");
    if (!_hits.count) return SGL(@"No matches");
    return _hits.count>=120 ? SGL(@"Showing the first 120 matches.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell=[t dequeueReusableCellWithIdentifier:@"result"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"result"];
    NSDictionary *hit=_hits[ip.row];
    UIListContentConfiguration *c=UIListContentConfiguration.subtitleCellConfiguration;
    c.text=hit[@"title"]; c.secondaryText=hit[@"note"];
    c.textProperties.numberOfLines=0; c.secondaryTextProperties.numberOfLines=0;
    c.image=[UIImage systemImageNamed:@"quote.bubble"];
    c.imageProperties.tintColor=UIColor.systemPinkColor;
    cell.contentConfiguration=c;
    cell.selectionStyle=UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row>=(NSInteger)_hits.count) return;
    NSDictionary *hit=_hits[ip.row];
    UIViewController *host=self.navigationController.presentingViewController;
    [host dismissViewControllerAnimated:YES completion:^{ openMoment(hit[@"track"],[hit[@"time"] integerValue]); }];
}
@end

void SGR18ShowLyricSearch(void) {
    SGMomentList *page=[[SGMomentList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.title=SGL(@"Search saved lyrics");
    presentPage(page);
}


static NSString *const quoteKey = @"synatify.music.quotes";
static NSArray *quotes(void) {
    NSMutableArray *rows = [NSMutableArray array];
    for (id row in [NSUserDefaults.standardUserDefaults arrayForKey:quoteKey]) {
        if (![row isKindOfClass:NSDictionary.class] || ![row[@"id"] isKindOfClass:NSString.class] ||
            ![row[@"name"] isKindOfClass:NSString.class] || ![row[@"detail"] isKindOfClass:NSString.class]) continue;
        [rows addObject:row];
    }
    return rows;
}
void SGR18SaveFavorite(NSString *track, SGKaraokeLine *line) {
    track = SGPersonalTrack(track);
    NSString *words = SGKaraokeLineText(line);
    if (!SGPersonalValidTrack(track) || !words.length || words.length > 4096) return;
    // Retain the previous R17 key shape for synced lines; untimed favorites use unique IDs.
    NSString *identifier = line.timing == SGKaraokeTimingNone ? NSUUID.UUID.UUIDString : [NSString stringWithFormat:@"%@.%ld",track,(long)line.start];
    SPTPlayerTrack *song = SGPlayerState().track;
    NSString *detail = [NSString stringWithFormat:@"%@ · %@",song.trackTitle?:@"",song.artistName?:@""];
    NSMutableArray *raw = [[NSUserDefaults.standardUserDefaults arrayForKey:quoteKey] mutableCopy] ?: [NSMutableArray array];
    for (id existing in [raw copy]) if ([existing isKindOfClass:NSDictionary.class] && [existing[@"id"] isEqual:identifier]) [raw removeObject:existing];
    [raw insertObject:@{@"id":identifier,@"track":track,@"name":words,@"detail":detail,@"time":@(line.timing == SGKaraokeTimingNone ? -1 : line.start)} atIndex:0];
    [NSUserDefaults.standardUserDefaults setObject:raw forKey:quoteKey];
    SGShowNotice(SGTopController(),SGL(@"Favorite lyrics"),SGL(@"Saved to your favorite lines."));
}
@interface SGR18Favorites : UITableViewController
@property(nonatomic,copy) NSArray *rows;
@end
@implementation SGR18Favorites
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=SGL(@"Favorite lyrics"); self.rows=quotes();
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.tableView.rowHeight=UITableViewAutomaticDimension; self.tableView.estimatedRowHeight=80;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.rows.count; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section { return self.rows.count ? nil : SGL(@"No favorite lines yet. Save a line from the lyrics menu."); }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"quote"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"quote"];
    NSDictionary *row=self.rows[path.row]; UIListContentConfiguration *content=UIListContentConfiguration.subtitleCellConfiguration;
    content.text=row[@"name"]; content.secondaryText=row[@"detail"]; content.textProperties.numberOfLines=0; content.secondaryTextProperties.numberOfLines=0;
    cell.contentConfiguration=content; return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    NSDictionary *row=self.rows[path.row];
    [self dismissViewControllerAnimated:YES completion:^{ openMoment(row[@"track"],[row[@"time"] integerValue]); }];
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style!=UITableViewCellEditingStyleDelete) return;
    NSString *identifier=self.rows[path.row][@"id"];
    NSMutableArray *raw=[[NSUserDefaults.standardUserDefaults arrayForKey:quoteKey] mutableCopy] ?: [NSMutableArray array];
    for (id item in [raw copy]) if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isEqual:identifier]) [raw removeObject:item];
    [NSUserDefaults.standardUserDefaults setObject:raw forKey:quoteKey]; self.rows=quotes(); [table reloadData];
}
@end
void SGR18ShowFavorites(void) { presentPage([[SGR18Favorites alloc] initWithStyle:UITableViewStyleInsetGrouped]); }
