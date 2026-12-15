#import "SGMusicTools.h"
#import "Core/SGCore.h"
#import "Shared/LyricsLibrary/SGLibraryStore.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/LocalFiles/SGLocalMetadata.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import <CommonCrypto/CommonDigest.h>

@interface SGMomentList : UITableViewController <UISearchResultsUpdating>
@property(nonatomic,strong) UISearchController *finder;
@property(nonatomic,copy) NSArray *hits;
@property(nonatomic) BOOL scanning, duplicates;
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
    if (_duplicates) return;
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
    if (_duplicates) return SGL(@"The files match byte for byte. No files were changed.");
    return _hits.count>=120 ? SGL(@"Showing the first 120 matches.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell=[t dequeueReusableCellWithIdentifier:@"result"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"result"];
    NSDictionary *hit=_hits[ip.row];
    UIListContentConfiguration *c=UIListContentConfiguration.subtitleCellConfiguration;
    c.text=hit[@"title"]; c.secondaryText=hit[@"note"];
    c.textProperties.numberOfLines=0; c.secondaryTextProperties.numberOfLines=0;
    c.image=[UIImage systemImageNamed:_duplicates ? @"doc.on.doc" : @"quote.bubble"];
    c.imageProperties.tintColor=UIColor.systemPinkColor;
    cell.contentConfiguration=c;
    cell.selectionStyle=_duplicates?UITableViewCellSelectionStyleNone:UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (_duplicates || ip.row>=(NSInteger)_hits.count) return;
    NSDictionary *hit=_hits[ip.row];
    UIViewController *host=self.navigationController.presentingViewController;
    [host dismissViewControllerAnimated:YES completion:^{ SGMusicOpenMoment(hit[@"track"],[hit[@"time"] integerValue]); }];
}
@end

void SGMusicShowSearch(void) {
    SGMomentList *page=[[SGMomentList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.title=SGL(@"Search saved lyrics");
    SGMusicPresent(page);
}

static NSData *digest(NSURL *url,NSUInteger expected,BOOL (^cancelled)(void)) {
    NSInputStream *stream=[NSInputStream inputStreamWithURL:url];
    [stream open];
    CC_SHA256_CTX sha;
    CC_SHA256_Init(&sha);
    unsigned char block[32768],hash[CC_SHA256_DIGEST_LENGTH];
    NSInteger n=0;
    NSUInteger total=0;
    while (!cancelled() && (n=[stream read:block maxLength:sizeof(block)])>0) {
        total+=(NSUInteger)n;
        if (total>expected) break;
        CC_SHA256_Update(&sha,block,(CC_LONG)n);
    }
    [stream close];
    if (n || total!=expected || !total || cancelled()) return nil;
    CC_SHA256_Final(hash,&sha);
    return [NSData dataWithBytes:hash length:sizeof(hash)];
}
void SGMusicCheckDuplicates(void) {
    SGMomentList *page=[[SGMomentList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.title=SGL(@"Find duplicate files");
    page.duplicates=YES;
    page.scanning=YES;
    page.generation=1;
    SGMusicPresent(page);
    __weak SGMomentList *weak=page;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        NSMutableDictionary *sizes=[NSMutableDictionary dictionary],*groups=[NSMutableDictionary dictionary];
        for (NSURL *url in SGLocalOwnedAudioFiles()) {
            NSNumber *length=nil;
            if (![url getResourceValue:&length forKey:NSURLFileSizeKey error:nil] || !length.unsignedLongLongValue) continue;
            if (!sizes[length]) sizes[length]=[NSMutableArray array];
            [sizes[length] addObject:url];
        }
        for (NSNumber *length in sizes) {
            if ([sizes[length] count]<2) continue;
            for (NSURL *url in sizes[length]) @autoreleasepool {
                if (weak.generation!=1) return;
                NSData *key=digest(url,length.unsignedIntegerValue,^BOOL{ return weak.generation!=1; });
                if (!key) continue;
                if (!groups[key]) groups[key]=[NSMutableArray array];
                [groups[key] addObject:url.lastPathComponent];
            }
        }
        NSMutableArray *hits=[NSMutableArray array];
        for (NSArray *files in groups.allValues) if (files.count>1) {
            [hits addObject:@{@"title":files.firstObject,@"note":[[files subarrayWithRange:NSMakeRange(1,files.count-1)] componentsJoinedByString:@"\n"]}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak.generation!=1) return;
            weak.hits=hits;
            weak.scanning=NO;
            [weak.tableView reloadData];
        });
    });
}
