#import "Core/SGCore.h"
#import "SGPersonal.h"
#import "Shared/MusicTools/SGMusicTools.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static void message(UIViewController *owner, NSString *text) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Personal lyrics library")
        message:SGL(text) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [owner presentViewController:alert animated:YES completion:nil];
}

static void failed(UIViewController *owner) {
    message(owner, @"Could not save lyrics. Check the file and available space.");
}

static void shareFile(UIViewController *owner, NSURL *url) {
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView = owner.view;
    share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(owner.view.bounds),CGRectGetMidY(owner.view.bounds),1,1);
    share.completionWithItemsHandler = ^(UIActivityType type, BOOL complete, NSArray *items, NSError *error) {
        [NSFileManager.defaultManager removeItemAtURL:url.URLByDeletingLastPathComponent error:nil];
    };
    SGPresentDark(share);
    [owner presentViewController:share animated:YES completion:nil];
}

static NSURL *exportURL(NSString *name) {
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]) return nil;
    return [dir URLByAppendingPathComponent:name];
}

@interface SGPersonalEditor : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic,copy) NSString *track;
@property(nonatomic,copy) NSDictionary *item, *metadata;
@property(nonatomic,strong) UITextView *input;
@end

@implementation SGPersonalEditor
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = self.item[@"name"] ?: SGL(@"+ Add lyrics");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    UILabel *help = [UILabel new];
    help.text = SGL(@"Paste text or edit timestamps directly. TXT, LRC, [MM:SS], [HH:MM:SS] and TTML.");
    help.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    help.textColor = UIColor.secondaryLabelColor;
    help.numberOfLines = 0;
    UIButton *file = [UIButton buttonWithType:UIButtonTypeSystem];
    [file setTitle:SGL(@"Choose from Files") forState:UIControlStateNormal];
    [file addTarget:self action:@selector(pick) forControlEvents:UIControlEventTouchUpInside];
    self.input = [UITextView new];
    self.input.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.input.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.input.text = self.item[@"text"];
    self.input.layer.cornerRadius = 12;
    self.input.smartQuotesType = UITextSmartQuotesTypeNo;
    self.input.smartDashesType = UITextSmartDashesTypeNo;
    self.input.autocorrectionType = UITextAutocorrectionTypeNo;
    self.input.accessibilityLabel = SGL(@"Lyrics");
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[help,file,self.input]];
    if (SGMusicActive(SGMusicTapSync)) {
        UIButton *tap = [UIButton buttonWithType:UIButtonTypeSystem];
        [tap setTitle:SGL(@"Time this line and advance") forState:UIControlStateNormal];
        [tap setImage:[UIImage systemImageNamed:@"timer"] forState:UIControlStateNormal];
        [tap addTarget:self action:@selector(timeLine) forControlEvents:UIControlEventTouchUpInside];
        [stack insertArrangedSubview:tap atIndex:2];
    }
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12]]];
}
- (void)timeLine {
    NSInteger ms = SGKaraokePositionMs();
    if (ms >= 0) ms = MAX(0, ms - SGKaraokeDelayMs());
    if (ms < 0 || ![SGPersonalTrack(SGKaraokePlayingTrack()) isEqual:SGPersonalTrack(self.track)]) {
        message(self,@"Play this song first."); return;
    }
    NSString *text = self.input.text;
    NSUInteger pos = self.input.selectedRange.location;
    if (!text.length || pos == NSNotFound || [text containsString:@"<tt"] || [text containsString:@"<p "]) {
        message(self,@"Choose a line in plain text or LRC."); return;
    }
    if (pos >= text.length) pos = 0;
    NSRange row = [text lineRangeForRange:NSMakeRange(pos,0)];
    NSString *old = [text substringWithRange:row];
    NSString *line = [old stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) return;
    NSRegularExpression *leading = [NSRegularExpression regularExpressionWithPattern:@"^ *\\[[0-9]{1,3}:[0-9]{2}(:[0-9]{2})?([.,][0-9]{1,3})?\\] *" options:0 error:nil];
    NSString *body = [leading stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0,line.length) withTemplate:@""];
    if ([body hasPrefix:@"["]) { message(self,@"Choose a line in plain text or LRC."); return; }
    NSString *next = [NSString stringWithFormat:@"[%02ld:%02ld.%03ld] %@",(long)(ms/60000),(long)(ms/1000%60),(long)(ms%1000),body];
    NSRange range=NSMakeRange(row.location,line.length);
    if (next.length+text.length-line.length>SGPersonalLimit) return;
    self.input.selectedRange = range;
    [self.input insertText:next];
    NSString *result = self.input.text;
    NSUInteger cursor = row.location + next.length;
    while (cursor < result.length && [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[result characterAtIndex:cursor]]) ++cursor;
    if (cursor < result.length) self.input.selectedRange = [result lineRangeForRange:NSMakeRange(cursor,0)];
    else self.input.selectedRange = NSMakeRange(row.location,next.length);
    [self.input scrollRangeToVisible:self.input.selectedRange];
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)pick {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    NSNumber *size;
    NSString *text = nil;
    if (url && [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] && size.unsignedLongLongValue <= SGPersonalLimit) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!text && data.length >= 2) {
            const unsigned char *bytes = data.bytes;
            if ((bytes[0]==255 && bytes[1]==254) || (bytes[0]==254 && bytes[1]==255))
                text = [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
        }
    }
    if (text.length) self.input.text = text;
    else message(self, @"Could not import the file");
}
- (void)save {
    NSString *text = self.input.text;
    NSString *track = self.track;
    NSString *root = SGPersonalTrack(track);
    NSDictionary *item = self.item;
    NSDictionary *metadata = self.metadata;
    NSString *key = item[@"key"] ?: [SGPersonalPrefix stringByAppendingString:NSUUID.UUID.UUIDString];
    NSString *format = SGL(@"Personal lyrics %lu");
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.input.editable = NO;
    __block BOOL invalid = NO;
    SGPersonalChange(^NSArray *(NSArray *rows) {
        NSString *ext = nil;
        if (!SGPersonalParse(text, @"Personal", &ext)) { invalid = YES; return nil; }
        if (item) return SGPersonalUpdate(rows,root,key,@{@"text":text,@"ext":ext});
        NSMutableSet *names = [NSMutableSet set];
        for (NSDictionary *other in rows) if ([other[@"track"] isEqual:root]) [names addObject:other[@"name"]];
        NSUInteger n = 1;
        NSString *name;
        do { name = [NSString stringWithFormat:format,(unsigned long)n++]; } while ([names containsObject:name]);
        NSDictionary *row = @{@"key":key,@"track":root,@"name":name,@"text":text,@"ext":ext,
            @"title":metadata[@"title"] ?: root,@"artist":metadata[@"artist"] ?: @""};
        return [rows arrayByAddingObject:row];
    }, ^(BOOL ok) {
        self.input.editable = YES;
        self.navigationItem.rightBarButtonItem.enabled = YES;
        if (!ok) {
            if (invalid) message(self, @"No valid lyrics. Check timestamps and the 1 MB limit.");
            else failed(self);
            return;
        }
        SGChoosePersonal(track,key);
        [self cancel];
    });
}
@end

static void editor(UIViewController *host, NSString *track, NSDictionary *row, NSDictionary *metadata) {
    SGPersonalEditor *page = [SGPersonalEditor new];
    page.track = track;
    page.item = row;
    SGLyricsQuery *query = SGLyricsQueryFor(track);
    page.metadata = @{@"title":query.title ?: metadata[@"title"] ?: track,
                      @"artist":query.artist ?: metadata[@"artist"] ?: @""};
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    SGPresentDark(nav);
    [host presentViewController:nav animated:YES completion:nil];
}

static UITableViewCell *cell(NSString *title, NSString *subtitle, NSString *symbol) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UIListContentConfiguration *configuration = [UIListContentConfiguration subtitleCellConfiguration];
    configuration.text = title;
    configuration.secondaryText = subtitle;
    configuration.image = symbol ? [UIImage systemImageNamed:symbol] : nil;
    configuration.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    c.contentConfiguration = configuration;
    c.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    return c;
}

@interface SGPersonalTrackPage : SGPage
@property(nonatomic,copy) NSString *track;
@property(nonatomic,copy) NSArray<NSDictionary *> *versions;
@end
@implementation SGPersonalTrackPage
- (void)reload {
    self.versions = SGPersonalVersions(self.track);
    [self.tableView reloadData];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(selection:) name:SGLyricsSourceChosenNotification object:nil];
}
- (void)selection:(NSNotification *)note { [self reload]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.versions.count+3; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    NSString *selected = SGLyricsChosenSource(self.track);
    UITableViewCell *c;
    BOOL checked = NO;
    if (!path.row) {
        c = cell(SGL(@"Automatic"),nil,@"wand.and.stars");
        checked = !selected;
    } else if (path.row == 1) {
        c = cell(SGL(@"No lyrics"),nil,@"speaker.slash");
        checked = [selected isEqual:SGLyricsOffKey];
    } else if (path.row-2 < (NSInteger)self.versions.count) {
        NSDictionary *item = self.versions[path.row-2];
        c = cell(item[@"name"],[item[@"ext"] uppercaseString],@"text.quote");
        checked = [selected isEqual:item[@"key"]];
        c.accessoryType = UITableViewCellAccessoryDetailButton;
    } else c = cell(SGL(@"+ Add lyrics"),nil,@"plus.circle");
    if (checked) c.accessoryType = UITableViewCellAccessoryCheckmark;
    return c;
}
- (void)change:(NSDictionary *)item patch:(NSDictionary *)patch {
    SGPersonalChange(^NSArray *(NSArray *rows) {
        return SGPersonalUpdate(rows,item[@"track"],item[@"key"],patch);
    }, ^(BOOL ok) {
        if (!ok) { failed(self); return; }
        if (!patch) SGForgetPersonal(self.track,item[@"key"]);
        else if ([SGLyricsChosenSource(self.track) isEqual:item[@"key"]]) SGChoosePersonal(self.track,item[@"key"]);
        [self reload];
    });
}
- (void)rename:(NSDictionary *)item {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Rename") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){ field.text = item[@"name"]; }];
    __weak UIAlertController *weak = alert;
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *name = [weak.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length && name.length<=160) [self change:item patch:@{@"name":name}];
        else failed(self);
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)options:(NSDictionary *)row {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:row[@"name"] message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Use these lyrics") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        SGChoosePersonal(self.track,row[@"key"]);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Edit lyrics and timing") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        editor(self,self.track,row,row);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Rename") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [self rename:row]; }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Export") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSURL *url = exportURL([@"Lyrics" stringByAppendingPathExtension:row[@"ext"]]);
        if (url && [row[@"text"] writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]) shareFile(self,url);
        else failed(self);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:SGL(@"Delete custom lyrics") message:row[@"name"] preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *choice){ [self change:row patch:nil]; }]];
        [confirm addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(confirm);
        [self presentViewController:confirm animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)table accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)path {
    [self options:self.versions[path.row-2]];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (!path.row) SGLyricsChooseAutomatic(self.track);
    else if (path.row==1) SGChoosePersonal(self.track,SGLyricsOffKey);
    else if (path.row-2 < (NSInteger)self.versions.count) [self options:self.versions[path.row-2]];
    else editor(self,self.track,nil,self.versions.firstObject);
}
@end

static SGPersonalTrackPage *trackPage(NSString *track) {
    SGPersonalTrackPage *page = [[SGPersonalTrackPage alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.track = track;
    page.title = SGPersonalVersions(track).firstObject[@"title"] ?: SGL(@"Add or edit lyrics");
    return page;
}
void SGPersonalOpen(NSString *track, BOOL add) {
    UIViewController *host = SGTopController();
    if (!host || !SGPersonalValidTrack(SGPersonalTrack(track))) return;
    if (add || !SGPersonalVersions(track).count) { editor(host,track,nil,nil); return; }
    SGPersonalTrackPage *page = trackPage(track);
    page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:page action:@selector(close)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    SGPresentDark(nav);
    [host presentViewController:nav animated:YES completion:nil];
}

@interface SGPersonalLibrary : SGPage <UISearchBarDelegate,UIDocumentPickerDelegate>
@property(nonatomic,strong) UISearchBar *search;
@property(nonatomic,copy) NSArray *songs;
@end
@implementation SGPersonalLibrary
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = SGL(@"Personal lyrics library");
    self.search = [UISearchBar new];
    self.search.placeholder = SGL(@"Song or artist");
    self.search.delegate = self;
    [self.search sizeToFit];
    self.tableView.tableHeaderView = self.search;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(selection:) name:SGLyricsSourceChosenNotification object:nil];
    SGPersonalMigrate(^(BOOL ok) {
        [self reload];
        if (!ok && self.view.window) failed(self);
    });
}
- (void)reload {
    NSString *term = self.search.text;
    NSMutableDictionary *unique = [NSMutableDictionary dictionary];
    for (NSDictionary *row in SGPersonalAll()) {
        NSMutableDictionary *song = [row mutableCopy];
        NSDictionary *local = SGLocalFileInfo(row[@"track"]);
        for (NSString *name in @[@"title",@"artist"]) if ([local[name] length]) song[name] = local[name];
        if (term.length && ![song[@"title"] localizedStandardContainsString:term] &&
            ![song[@"artist"] localizedStandardContainsString:term]) continue;
        unique[row[@"track"]] = song;
    }
    self.songs = [unique.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"title"] localizedStandardCompare:b[@"title"]];
    }];
    [self.tableView reloadData];
}
- (void)selection:(NSNotification *)note { [self reload]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }
- (void)searchBar:(UISearchBar *)search textDidChange:(NSString *)text { [self reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)search { [search resignFirstResponder]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section ? self.songs.count : 3; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (!path.section) {
        if (!path.row) return cell(SGL(@"Add or edit lyrics"),SGL(@"Now playing"),@"text.badge.plus");
        if (path.row==1) return cell(SGL(@"Import lyrics ZIP"),nil,@"square.and.arrow.down");
        return cell(SGL(@"Export lyrics ZIP"),nil,@"square.and.arrow.up");
    }
    NSDictionary *song = self.songs[path.row];
    UITableViewCell *c = cell(song[@"title"],song[@"artist"],@"music.note");
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    NSString *cover = SGLocalFileCoverPath(SGLocalFileEditFor(song[@"track"]));
    if (cover) {
        __weak UITableViewCell *weak = c;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
            UIImage *image = [[UIImage imageWithContentsOfFile:cover] imageByPreparingThumbnailOfSize:CGSizeMake(44,44)];
            if (image) dispatch_async(dispatch_get_main_queue(), ^{
                UIListContentConfiguration *content = (id)weak.contentConfiguration;
                content.image = image;
                weak.contentConfiguration = content;
            });
        });
    }
    return c;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section) { SGShowPage(self,trackPage(self.songs[path.row][@"track"])); return; }
    if (!path.row) {
        NSString *track = SGKaraokePlayingTrack();
        if (!SGPersonalValidTrack(SGPersonalTrack(track))) message(self, @"Play a song first.");
        else SGPersonalOpen(track, NO);
    } else if (path.row==1) {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeZIP] asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else {
        NSArray *rows = SGPersonalAll();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            NSURL *url = exportURL(@"SYNA-Lyrics.zip");
            BOOL ok = url && SGPersonalZip(url, SGPersonalEncode(rows));
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) shareFile(self,url);
                else failed(self);
            });
        });
    }
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    SGPersonalChange(^NSArray *(NSArray *rows) {
        NSArray *add = SGPersonalDecode(SGPersonalUnzip(url));
        if (!add.count) return nil;
        for (NSDictionary *item in add) @autoreleasepool {
            NSString *ext = nil;
            if (!SGPersonalParse(item[@"text"], item[@"name"], &ext) || ![ext isEqual:item[@"ext"]]) return nil;
        }
        return SGPersonalMerge(rows,add);
    }, ^(BOOL ok){
        if (ok) [self reload];
        message(self, ok ? @"Lyrics imported." : @"Could not import the file");
    });
}
@end
UIViewController *SGPersonalPage(void) {
    return [[SGPersonalLibrary alloc] initWithStyle:UITableViewStyleInsetGrouped];
}

@interface SGPersonalTimingPage : SGPage
@property(nonatomic,strong) NSMutableArray<NSNumber *> *order;
@end
@implementation SGPersonalTimingPage
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = SGL(@"Lyrics type priority");
    self.order = [SGTimingOrder() mutableCopy];
    self.tableView.editing = YES;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.order.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    NSArray *names = @[@"Word by word",@"Line by line",@"Not synced"];
    UITableViewCell *c = cell(SGL(names[self.order[path.row].unsignedIntegerValue]),nil,nil);
    c.showsReorderControl = YES;
    return c;
}
- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path { return NO; }
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (from.row == to.row) return;
    NSNumber *type = self.order[from.row];
    [self.order removeObjectAtIndex:from.row];
    [self.order insertObject:type atIndex:to.row];
    [NSUserDefaults.standardUserDefaults setObject:[self.order copy] forKey:SGTimingOrderKey];
    SGLyricsPolicyChanged();
}
@end
UIViewController *SGTimingPage(void) {
    return [[SGPersonalTimingPage alloc] initWithStyle:UITableViewStyleInsetGrouped];
}
