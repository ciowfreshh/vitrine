#import "SGMusicTools.h"
#import "SGMusicPolicy.h"
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Navigation/Links.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/LyricsSources/SGPersonal.h"

static NSArray<NSArray *> *features(void) {
    static NSArray *items;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        items=@[
            @[@"pins", @"Pinned music", @"Keep songs, albums and playlists together", @"pin.fill"],
            @[@"quotes", @"Favorite lines", @"Save a lyric and jump back to its timestamp", @"quote.bubble.fill"],
            @[@"search", @"Search saved lyrics", @"Search original lyrics and translations offline", @"text.magnifyingglass"],
            @[@"tap", @"Tap to sync", @"Timestamp each line in the personal lyrics editor", @"timer"],
            @[@"loop", @"Repeat A–B", @"Rehearse part of a song", @"repeat"],
            @[@"trim", @"Playback range", @"Skip the intro or outro on selected songs", @"scissors"],
            @[@"replay", @"Weekly mix", @"Your most played tracks in the last seven days", @"music.note.list"],
            @[@"queue", @"Saved queues", @"Save upcoming tracks and add them again later", @"text.badge.plus"],
            @[@"profile", @"Sound by device", @"Speed, pitch and reverb for each audio output", @"headphones"],
            @[@"duplicates", @"Find duplicate files", @"Compare local audio files without deleting anything", @"doc.on.doc"],
            @[@"far", @"Long swipe", @"A second shortcut on each side in Song swipes", @"arrow.left.arrow.right"]
        ];
    });
    return items;
}

static NSString *flag(NSInteger i) {
    return [@"synatify.experiment." stringByAppendingString:features()[i][0]];
}
BOOL SGMusicActive(SGMusicExperiment feature) {
    // Freeze before the first settings write. No restarting the app programmatically.
    static uint64_t active;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger i=0; i<SGMusicCount; ++i)
            if (SGFlag(flag(i),NO)) active |= UINT64_C(1)<<i;
    });
    return SGMusicFeature(active,(unsigned)feature);
}

BOOL SGMusicHasMenu(void) {
    for (NSInteger i=0; i<SGMusicCount; ++i)
        if (i!=SGMusicTapSync && i!=SGMusicDuplicates && i!=SGMusicLongSwipe && SGMusicActive((SGMusicExperiment)i)) return YES;
    return NO;
}

void SGMusicMessage(NSString *text) {
    UIViewController *host=SGTopController();
    if (!host || [host isKindOfClass:UIAlertController.class]) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:SGL(@"Synatify") message:SGL(text) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [host presentViewController:alert animated:YES completion:nil];
}
void SGMusicPresent(UIViewController *page) {
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle=UIModalPresentationPageSheet;
    nav.sheetPresentationController.prefersGrabberVisible=YES;
    [nav setNavigationBarHidden:NO];
    SGPresentDark(nav);
    [SGTopController() presentViewController:nav animated:YES completion:nil];
}

static NSString *const pinKey=@"synatify.music.pins", *const quoteKey=@"synatify.music.quotes", *const queueKey=@"synatify.music.queues";
static BOOL validURI(NSString *uri) {
    return [uri isKindOfClass:NSString.class] && [uri hasPrefix:@"spotify:track:"] && uri.length==36 &&
           SGPersonalValidTrack([uri substringFromIndex:14]);
}
static NSArray *saved(NSString *key) {
    NSMutableArray *result=[NSMutableArray array];
    for (id item in [NSUserDefaults.standardUserDefaults arrayForKey:key]) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"name"] isKindOfClass:NSString.class] ||
            ![item[@"id"] isKindOfClass:NSString.class] || ![item[@"detail"] isKindOfClass:NSString.class]) continue;
        [result addObject:item];
    }
    return result;
}
static void put(NSString *key, NSDictionary *item, BOOL remove) {
    NSMutableArray *rows=[saved(key) mutableCopy];
    for (NSDictionary *other in [rows copy]) if ([other[@"id"] isEqual:item[@"id"]]) [rows removeObject:other];
    if (!remove) {
        if (rows.count>=([key isEqual:queueKey]?25:500)) { SGMusicMessage(@"The list is full. Remove an item first."); return; }
        [rows insertObject:item atIndex:0];
    }
    [NSUserDefaults.standardUserDefaults setObject:rows forKey:key];
}
static NSArray *week(NSArray<SGPlay *> *plays) {
    NSTimeInterval cutoff=NSDate.date.timeIntervalSince1970-7*86400;
    NSMutableDictionary *counts=[NSMutableDictionary dictionary], *recent=[NSMutableDictionary dictionary];
    for (SGPlay *entry in plays) {
        if (entry.end<cutoff || !validURI(entry.uri)) continue;
        counts[entry.uri]=@([counts[entry.uri] integerValue]+1);
        recent[entry.uri]=entry;
    }
    NSArray *order=[counts keysSortedByValueUsingSelector:@selector(compare:)];
    NSMutableArray *songs=[NSMutableArray array];
    for (NSString *uri in order.reverseObjectEnumerator) {
        SGPlay *play=recent[uri];
        [songs addObject:@{@"id":uri,@"name":play.title?:uri,@"detail":[NSString stringWithFormat:SGL(@"%@ · %ld plays"),play.artist?:@"",(long)[counts[uri] integerValue]]}];
        if (songs.count==25) break;
    }
    return songs;
}
static void appendQueue(NSArray *ids) {
    SGQueueTrackURIs(ids, ^(NSUInteger count,NSString *error) {
        SGMusicMessage(count ? @"Added to queue" : error);
    });
}

@interface SGMusicShelf : UITableViewController
@property(nonatomic,copy) NSString *key;
@property(nonatomic,copy) NSArray *rows;
@end
@implementation SGMusicShelf
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=70;
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    if (!_key && _rows.count) self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"text.badge.plus"] style:UIBarButtonItemStylePlain target:self action:@selector(all)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel=SGL(@"Add to queue");
}
- (void)all { appendQueue([_rows valueForKey:@"id"]); }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return _rows.count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (!_rows.count) return SGL(@"No items yet");
    if ([_key isEqual:queueKey]) return SGL(@"Tap a queue to append it. Your current queue is preserved.");
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell=[tv dequeueReusableCellWithIdentifier:@"song"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"song"];
    NSDictionary *item=_rows[ip.row];
    UIListContentConfiguration *c=UIListContentConfiguration.subtitleCellConfiguration;
    c.text=item[@"name"];
    c.secondaryText=item[@"detail"];
    c.textProperties.numberOfLines=3;
    c.secondaryTextProperties.numberOfLines=2;
    c.textProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    c.image=[UIImage systemImageNamed:[_key isEqual:quoteKey]?@"quote.bubble.fill":[_key isEqual:queueKey]?@"music.note.list":[_key isEqual:pinKey]?@"pin.fill":@"play.circle.fill"];
    c.imageProperties.tintColor=UIColor.systemPinkColor;
    cell.contentConfiguration=c;
    return cell;
}
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return _key!=nil; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style!=UITableViewCellEditingStyleDelete || !_key || ip.row>=(NSInteger)_rows.count) return;
    put(_key,_rows[ip.row],YES);
    self.rows=saved(_key);
    [tv reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *item=_rows[ip.row];
    if ([_key isEqual:queueKey]) {
        if ([item[@"tracks"] isKindOfClass:NSArray.class]) appendQueue(item[@"tracks"]);
    } else if ([_key isEqual:quoteKey]) {
        if (!SGPersonalValidTrack(item[@"track"])) return;
        [self dismissViewControllerAnimated:YES completion:^{ SGMusicOpenMoment(item[@"track"],[item[@"time"] integerValue]); }];
    } else {
        NSString *uri=item[@"id"];
        if (!validURI(uri) && ![uri hasPrefix:@"spotify:album:"] && ![uri hasPrefix:@"spotify:playlist:"]) return;
        [self dismissViewControllerAnimated:YES completion:^{
            if (!SGOpenSpotifyURI([NSURL URLWithString:uri])) SGMusicMessage(@"Spotify could not open this item.");
        }];
    }
}
@end

static void showShelf(SGMusicExperiment kind) {
    SGMusicShelf *page=[[SGMusicShelf alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.title=SGL(features()[kind][1]);
    page.key=kind==SGMusicPins?pinKey:kind==SGMusicQuotes?quoteKey:kind==SGMusicQueue?queueKey:nil;
    if (page.key) {
        page.rows = saved(page.key);
        SGMusicPresent(page);
        return;
    }
    [SGListeningLog() withPlays:^(NSArray<SGPlay *> *plays) {
        NSArray *rows = week(plays);
        dispatch_async(dispatch_get_main_queue(), ^{
            page.rows = rows;
            SGMusicPresent(page);
        });
    }];
}

static void saveQueue(void) {
    NSMutableArray *ids=[NSMutableArray array];
    for (SPTPlayerTrack *entry in SGPlayerState().future) {
        if (![entry respondsToSelector:@selector(URI)]) continue;
        NSString *uri=SGURIString(entry.URI);
        if (validURI(uri)) [ids addObject:uri];
        if (ids.count==100) break;
    }
    if (!ids.count) { SGMusicMessage(@"No upcoming Spotify tracks."); return; }
    NSString *date=[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
    put(queueKey,@{@"id":NSUUID.UUID.UUIDString, @"name":SGPlayerState().track.trackTitle?:date,
        @"detail":[NSString stringWithFormat:SGL(@"%@ · %ld songs"),date,(long)ids.count],@"tracks":ids},NO);
    showShelf(SGMusicQueue);
}

static void saveQuote(void) {
    NSString *track=SGKaraokePlayingTrack();
    NSArray *lines=SGPresentationLyrics(track);
    NSInteger pos=SGKaraokePositionMs()-SGKaraokeDelayMs();
    NSInteger i=lines.count && pos>=0 ? SGKaraokeLeadLine(lines,pos) : -1;
    if (i<0 || i>=(NSInteger)lines.count || SGKaraokeLinesTiming(lines)==SGKaraokeTimingNone) { SGMusicMessage(@"Play a synced line first."); return; }
    SGKaraokeLine *line=lines[i];
    NSString *words=SGKaraokeLineText(line);
    if (!words.length || words.length>4096 || !SGPersonalValidTrack(SGPersonalTrack(track))) return;
    SPTPlayerTrack *song=SGPlayerState().track;
    put(quoteKey,@{@"track":SGPersonalTrack(track),@"id":[NSString stringWithFormat:@"%@.%ld",SGPersonalTrack(track),(long)line.start],
        @"name":words,@"detail":[NSString stringWithFormat:@"%@ · %@  %ld:%02ld",song.trackTitle?:@"",song.artistName?:@"",(long)line.start/60000,(long)line.start/1000%60],@"time":@(line.start)},NO);
    showShelf(SGMusicQuotes);
}

static UIAction *action(NSString *label, NSString *icon, void (^block)(void)) {
    return [UIAction actionWithTitle:SGL(label) image:[UIImage systemImageNamed:icon] identifier:nil handler:^(UIAction *a) {
        dispatch_async(dispatch_get_main_queue(),block);
    }];
}
static UIAction *pin(NSString *uri,NSString *name,NSString *note,NSString *label) {
    BOOL exists=[[saved(pinKey) valueForKey:@"id"] containsObject:uri];
    return action(exists ? @"Unpin" : label, exists?@"pin.slash":@"pin", ^{
        put(pinKey,@{@"id":uri,@"name":name?:uri,@"detail":note?:@""},exists);
    });
}
UIMenu *SGMusicToolsMenu(void) {
    if (!SGMusicHasMenu()) return nil;
    SPTPlayerState *state=SGPlayerState();
    NSString *uri=SGURIString(state.track.URI), *context=SGURIString(state.contextURI);
    if (!validURI(uri) && ![uri hasPrefix:@"spotify:local:"]) return nil;
    NSMutableArray *items=[NSMutableArray array];
    if (SGMusicActive(SGMusicPins)) {
        if (validURI(uri)) [items addObject:pin(uri,state.track.trackTitle,state.track.artistName,@"Pin this song")];
        if ([context hasPrefix:@"spotify:playlist:"] || [context hasPrefix:@"spotify:album:"]) {
            NSString *kind=[context hasPrefix:@"spotify:playlist:"]?@"Playlist":@"Album";
            NSString *title=[kind isEqual:@"Album"]?state.track.metadata[@"album_title"]:state.track.metadata[@"context_description"];
            if (![title isKindOfClass:NSString.class] || !title.length) title=state.track.trackTitle;
            [items addObject:pin(context,title,SGL(kind),@"Pin current album or playlist")];
        }
        [items addObject:action(@"Pinned music",@"pin.fill",^{ showShelf(SGMusicPins); })];
    }
    if (SGMusicActive(SGMusicQuotes)) {
        [items addObject:action(@"Save current line",@"quote.bubble",^{ if ([uri isEqual:SGURIString(SGPlayerState().track.URI)]) saveQuote(); })];
        [items addObject:action(@"Favorite lines",@"heart.text.square",^{ showShelf(SGMusicQuotes); })];
    }
    if (SGMusicActive(SGMusicSearch)) [items addObject:action(@"Search saved lyrics",@"text.magnifyingglass",^{ SGMusicShowSearch(); })];
    [items addObjectsFromArray:SGMusicPracticeItems(uri)];
    if (SGMusicActive(SGMusicReplay)) [items addObject:action(@"Weekly mix",@"music.note.list",^{ showShelf(SGMusicReplay); })];
    if (SGMusicActive(SGMusicQueue)) {
        [items addObject:action(@"Save upcoming tracks",@"text.badge.plus",^{ saveQueue(); })];
        [items addObject:action(@"Saved queues",@"music.note.list",^{ showShelf(SGMusicQueue); })];
    }
    if (!items.count) return nil;
    return [UIMenu menuWithTitle:SGL(@"Music tools") image:[UIImage systemImageNamed:@"music.note"] identifier:@"synatify.music.tools" options:0 children:items];
}

UIViewController *SGMusicExperimentsPage(void) {
    NSMutableArray *rows=[NSMutableArray array], *buttons=[NSMutableArray array];
    for (NSInteger i=0;i<SGMusicCount;++i) {
        NSArray *item=features()[i];
        [rows addObject:SGWithTile(SGOptionRow(item[1],item[2],flag(i)),item[3],UIColor.systemPinkColor)];
        if (!SGMusicActive((SGMusicExperiment)i)) continue;
        if (i==SGMusicPins || i==SGMusicQuotes || i==SGMusicQueue || i==SGMusicReplay || i==SGMusicSearch || i==SGMusicDuplicates) {
            [buttons addObject:SGWithSymbol(SGActionRow(item[1],nil,^{
                if (i==SGMusicSearch) SGMusicShowSearch();
                else if (i==SGMusicDuplicates) SGMusicCheckDuplicates();
                else showShelf((SGMusicExperiment)i);
            }),item[3])];
        }
    }
    NSMutableArray *sections=[NSMutableArray array];
    if (buttons.count) [sections addObject:SGSection(@"Music tools",buttons)];
    [sections addObject:SGSection(nil,rows)];
    return [[SGModPage alloc] initWithTitle:@"Experimental features" intro:@"Close and reopen Spotify to apply changes. Player tools appear in the song menu." sections:sections footer:nil];
}
