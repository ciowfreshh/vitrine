#import "SGLyricsLibrary.h"
#import "SGLibraryModel.h"
#import "SGLibraryOriginal.h"
#import "SGLibraryScan.h"
#import "SGLibraryStore.h"
#import "SGChatGPTBatch.h"
#import "Core/SGLanguage.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/LyricsTranslation/BatchTranslation.h"
#import "Shared/LyricsTranslation/SGChatGPTAccount.h"
#import "Shared/LyricsTranslation/SGChatGPTSettings.h"
#import "Shared/LyricsTranslation/SGChatGPTTranslation.h"
#import "Shared/LyricsTranslation/SGVietnameseLyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Player/SGLastTrack.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *statusTitle(NSString *status) {
    if ([status isEqual:@"translated"]) return @"Đã dịch";
    if ([status isEqual:@"original"]) return @"Có lời gốc";
    if ([status isEqual:@"error"]) return @"Lỗi tải";
    return @"Chưa có lời";
}

@interface SGLibraryPage : SGPage <UISearchResultsUpdating, UIDocumentPickerDelegate>
@end

@implementation SGLibraryPage {
    NSArray<NSDictionary *> *_all, *_visible;
    NSMutableSet<NSString *> *_selected;
    UISearchController *_search;
    UILabel *_status;
    UIBarButtonItem *_actions;
    NSString *_filter;
    NSURL *_export;
    NSUInteger _refresh, _searchRevision;
    NSUInteger _offlineTranslations;
    NSMutableDictionary<NSString *, NSNumber *> *_translationStatus;
    NSString *_translationStatusLanguage;
    NSMutableSet<NSString *> *_dirtyTracks;
    BOOL _queuedRefresh, _invalidateTranslations;
    BOOL _busy;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thư viện bản dịch";
    _selected = [NSMutableSet set];
    _dirtyTracks = [NSMutableSet set];
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchResultsUpdater = self;
    _search.searchBar.placeholder = @"Tìm bài hát hoặc nghệ sĩ";
    self.definesPresentationContext = YES;
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    _actions = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil];
    _actions.accessibilityLabel = @"Tác vụ thư viện";
    UIBarButtonItem *import = [[UIBarButtonItem alloc] initWithTitle:@"Nhập" style:UIBarButtonItemStylePlain
        target:self action:@selector(pickImport)];
    self.navigationItem.rightBarButtonItems = @[_actions, import];
    _status = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 82)];
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 0;
    _status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _status.adjustsFontForContentSizeCategory = YES;
    _status.textColor = UIColor.secondaryLabelColor;
    self.tableView.tableHeaderView = _status;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(libraryChanged:) name:SGLibraryDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scanChanged:) name:SGLibraryScanDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scanChanged:) name:SGChatGPTBatchDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(libraryChanged:) name:SGLyricsTranslationsDidChangeNotification object:nil];
    [self updateStatus];
    [self refresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    SGDressPageBar(self);
    [SGLibraryScanner.shared resumeIfNeeded];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGDressPageBar(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    SGUndressPageBar(self);
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView { SGPlacePageBar(self); }

- (void)libraryChanged:(NSNotification *)notification {
    if (SGLibraryTrackID(notification.object)) [_dirtyTracks addObject:notification.object];
    else if ([notification.name isEqual:SGLyricsTranslationsDidChangeNotification] || !SGLibraryScanner.shared.running) _invalidateTranslations = YES;
    if (_queuedRefresh) return;
    _queuedRefresh = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        self->_queuedRefresh = NO;
        [self refresh];
    });
}
- (void)scanChanged:(NSNotification *)notification { [self updateStatus]; }

- (void)updateStatus {
    SGLibraryScanner *scanner = SGLibraryScanner.shared;
    _status.text = [NSString stringWithFormat:@"%lu có lời offline · %lu có bản dịch · %lu đã chọn\n%@",
        (unsigned long)_all.count, (unsigned long)_offlineTranslations, (unsigned long)_selected.count,
        SGChatGPTBatch.shared.progress ?: scanner.progress ?: @"Quét Bài hát đã thích để tải lời gốc."];
    [self updateMenu];
}

- (void)refresh {
    NSUInteger revision = ++_refresh;
    NSSet *dirtyTracks = [_dirtyTracks copy];
    [_dirtyTracks removeAllObjects];
    BOOL invalidate = _invalidateTranslations;
    _invalidateTranslations = NO;
    dispatch_async(SGLibraryQueue(), ^{
        NSMutableArray *results = [NSMutableArray array];
        NSString *language = SGLyricsTranslationTarget();
        if (invalidate || ![self->_translationStatusLanguage isEqual:language]) {
            self->_translationStatusLanguage = language;
            self->_translationStatus = [NSMutableDictionary dictionary];
        }
        NSMutableDictionary *status = self->_translationStatus;
        for (NSString *trackID in dirtyTracks) [status removeObjectForKey:trackID];
        SGLibraryStore *store = SGLibraryLocalStore();
        NSUInteger translatedCount = 0;
        for (NSDictionary *track in [store summaries]) @autoreleasepool {
            if (!SGLibraryHasNamedLyrics(track)) continue;
            NSString *trackID = track[@"trackId"];
            NSNumber *cached = status[trackID];
            if (!cached) {
                BOOL translated = [track[@"status"] isEqual:@"translated"];
                if (SGLyricsHasSavedTranslation(trackID, language)) {
                    NSArray *lines = SGLibraryTranslationLines([store track:trackID error:nil], NULL);
                    SGLyricsSyncSavedTranslation(trackID, language, lines);
                    translated = SGKaraokeHasTranslations(lines);
                }
                cached = status[trackID] = @(translated);
            }
            if (cached.boolValue) {
                translatedCount++;
                NSMutableDictionary *withStatus = [track mutableCopy];
                withStatus[@"status"] = @"translated";
                [results addObject:withStatus];
            } else [results addObject:track];
        }
        NSSet *ids = [NSSet setWithArray:[results valueForKey:@"trackId"]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (revision != self->_refresh) return;
            self->_all = results;
            self->_offlineTranslations = translatedCount;
            [self->_selected intersectSet:ids];
            [self applyFilter];
            [self updateStatus];
        });
    });
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController { [self applyFilter]; }

- (void)applyFilter {
    NSString *query = [_search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *filter = _filter;
    NSArray *all = _all;
    NSUInteger revision = ++_searchRevision;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *results = [NSMutableArray array];
        for (NSDictionary *track in all) {
            if (filter && ![track[@"status"] isEqual:filter]) continue;
            if (query.length) {
                NSString *title = track[@"title"];
                NSString *artists = [track[@"artists"] componentsJoinedByString:@" · "];
                if (![title localizedStandardContainsString:query] && ![artists localizedStandardContainsString:query] &&
                    ![track[@"trackId"] localizedStandardContainsString:query]) continue;
            }
            [results addObject:track];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (revision != self->_searchRevision) return;
            self->_visible = results;
            [self.tableView reloadData];
        });
    });
}

- (UIAction *)action:(NSString *)title symbol:(NSString *)symbol selector:(SEL)selector disabled:(BOOL)disabled {
    __weak typeof(self) weakSelf = self;
    UIAction *action = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(__kindof UIAction *item) {
        [weakSelf performSelector:selector withObject:nil afterDelay:0];
    }];
    action.attributes = disabled ? UIMenuElementAttributesDisabled : 0;
    return action;
}

- (void)updateMenu {
    __weak typeof(self) weakSelf = self;
    NSMutableArray *filters = [NSMutableArray array];
    for (NSString *value in @[@"all", @"original", @"translated"]) {
        BOOL all = [value isEqual:@"all"];
        NSString *title = all ? @"Mọi bài có lời offline" :
            [value isEqual:@"translated"] ? @"Có bản dịch offline" : @"Chỉ có lời gốc offline";
        UIAction *action = [UIAction actionWithTitle:title
            image:nil identifier:nil handler:^(__kindof UIAction *item) {
                SGLibraryPage *page = weakSelf;
                if (!page) return;
                page->_filter = all ? nil : value;
                [page applyFilter];
                [page updateMenu];
            }];
        action.state = (all ? !_filter : [_filter isEqual:value]) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [filters addObject:action];
    }
    BOOL scan = SGLibraryScanner.shared.isRunning;
    NSMutableArray *actions = [NSMutableArray arrayWithArray:@[
        [self action:scan ? @"Tạm dừng quét" : @"Quét / tiếp tục Bài hát đã thích"
               symbol:scan ? @"pause.circle" : @"heart" selector:@selector(scan) disabled:_busy],
        [self action:@"Quét lại Bài hát đã thích" symbol:@"arrow.clockwise" selector:@selector(rescan) disabled:scan || _busy],
        [self action:@"Nguồn lời được cấp phép" symbol:@"link" selector:@selector(editSource) disabled:scan || _busy],
        [self action:@"Lời của bài đang phát" symbol:@"music.note" selector:@selector(showPlaying) disabled:NO],
        [self action:@"Lưu bài đang phát" symbol:@"plus.circle" selector:@selector(savePlaying) disabled:scan || _busy],
        [UIMenu menuWithTitle:@"Lọc theo trạng thái" image:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle"]
                   identifier:nil options:0 children:filters],
        [self action:@"Chọn tất cả" symbol:@"checkmark.circle" selector:@selector(selectAll) disabled:!_all.count],
        [self action:@"Bỏ chọn tất cả" symbol:@"circle" selector:@selector(clearSelection) disabled:!_selected.count],
        [self action:@"Xuất mục đã chọn" symbol:@"square.and.arrow.up" selector:@selector(exportSelected) disabled:!_selected.count || _busy || scan],
        [self action:@"Xuất tất cả" symbol:@"square.and.arrow.up.on.square" selector:@selector(exportAll) disabled:!_all.count || _busy || scan],
        [self action:@"Xuất lời và toàn bộ bản dịch offline" symbol:@"archivebox" selector:@selector(exportOffline) disabled:_busy || _export != nil],
        [self action:@"Nhập JSON hoặc ZIP" symbol:@"square.and.arrow.down" selector:@selector(pickImport) disabled:_busy],
        [self action:@"Xóa lời lưu của mục đã chọn" symbol:@"trash" selector:@selector(confirmDelete) disabled:!_selected.count || _busy || scan],
    ]];
    SGChatGPTBatch *queue = SGChatGPTBatch.shared;
    NSMutableArray *translate = [NSMutableArray array];
    if (queue.pending) {
        [translate addObject:[self action:SGL(queue.running ? @"Pause translation" : @"Resume translation") symbol:queue.running ? @"pause" : @"play"
            selector:queue.running ? @selector(pauseQueue) : @selector(resumeQueue) disabled:NO]];
        [translate addObject:[self action:SGL(@"Cancel translation queue") symbol:@"xmark" selector:@selector(cancelQueue) disabled:NO]];
    } else if (SGChatGPTChosen()) {
        [translate addObject:[self action:SGL(@"Translate selected songs") symbol:@"sparkles" selector:@selector(translateSelected) disabled:!_selected.count || _busy]];
        [translate addObject:[self action:SGL(@"Translate scanned Liked Songs") symbol:@"heart" selector:@selector(translateLiked) disabled:scan || _busy]];
    }
    if (translate.count) [actions insertObject:[UIMenu menuWithTitle:SGL(@"ChatGPT translation queue")
        image:[UIImage systemImageNamed:@"sparkles"] identifier:nil options:0 children:translate] atIndex:0];
    _actions.menu = [UIMenu menuWithChildren:actions];
}

- (void)queueError:(NSError *)error {
    if (error) SGChatGPTPresentResult(self, @"ChatGPT Account", error.userInfo[NSLocalizedDescriptionKey] ?: SGChatGPTErrorText(error));
}

- (void)translateSelected {
    [self queueError:[SGChatGPTBatch.shared startTracks:[_selected.allObjects sortedArrayUsingSelector:@selector(compare:)]
        language:SGLyricsTranslationTarget()]];
}

- (void)translateLiked {
    dispatch_async(SGLibraryQueue(), ^{
        NSSet *liked = SGLibraryScannedLikedIDs();
        NSMutableArray *tracks = [NSMutableArray array];
        for (NSDictionary *summary in [SGLibraryLocalStore() summaries])
            if ([liked containsObject:summary[@"trackId"]] && SGLibraryHasNamedLyrics(summary)) [tracks addObject:summary[@"trackId"]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!tracks.count) SGChatGPTPresentResult(self, @"ChatGPT Account", SGL(@"Scan Liked Songs before translating them."));
            else [self queueError:[SGChatGPTBatch.shared startTracks:tracks language:SGLyricsTranslationTarget()]];
        });
    });
}

- (void)pauseQueue { [SGChatGPTBatch.shared pause]; }
- (void)resumeQueue { [self queueError:[SGChatGPTBatch.shared resume]]; }

- (void)cancelQueue {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Cancel translation queue")
        message:SGL(@"Completed translations stay saved.") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Keep queue") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel translation queue") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [SGChatGPTBatch.shared cancel];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)scan {
    SGLibraryScanner *scanner = SGLibraryScanner.shared;
    if (scanner.isRunning) [scanner pause];
    else {
        NSString *address = [NSUserDefaults.standardUserDefaults stringForKey:SGLibrarySourcePreference];
        [scanner startWithSource:address.length ? [NSURL URLWithString:address] : nil];
    }
}

- (void)rescan {
    NSString *address = [NSUserDefaults.standardUserDefaults stringForKey:SGLibrarySourcePreference];
    [SGLibraryScanner.shared rescanWithSource:address.length ? [NSURL URLWithString:address] : nil];
}

- (void)alert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showPlaying { SGShowPage(self, SGLibraryPlayingLyricsPage()); }

- (void)editSource {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Nguồn lời được cấp phép"
        message:@"Nhập địa chỉ HTTPS của kho lời mà bạn có quyền tải và xuất. Kho trả một tệp <Spotify track ID>.json theo định dạng Thư viện cho mỗi bài. Bỏ trống để tự lấy lời từ Spotify và các nguồn đã bật trong Tính năng nâng cao."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = [NSUserDefaults.standardUserDefaults stringForKey:SGLibrarySourcePreference];
        field.placeholder = @"https://";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(__kindof UIAlertAction *action) {
        NSString *address = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSURLComponents *parts = [NSURLComponents componentsWithString:address ?: @""];
        if (address.length && (![parts.scheme.lowercaseString isEqual:@"https"] || !parts.host.length ||
                               parts.user || parts.password || parts.query || parts.fragment || !parts.URL)) {
            [self alert:@"Địa chỉ không hợp lệ" message:@"Dùng một địa chỉ HTTPS đầy đủ, không kèm thông tin xác thực."];
            return;
        }
        if (address.length) [NSUserDefaults.standardUserDefaults setObject:parts.URL.absoluteString forKey:SGLibrarySourcePreference];
        else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGLibrarySourcePreference];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)savePlaying {
    if (_busy || SGLibraryScanner.shared.isRunning) return;
    NSString *track = SGKaraokePlayingTrack();
    SGShownTrack *shown = SGShownTrackNow();
    if (!SGLibraryTrackID(track) || !shown.current || !shown.title.length || !shown.artist.length ||
        ![shown.uri isEqualToString:[@"spotify:track:" stringByAppendingString:track]]) {
        [self alert:@"Không lưu được bài" message:@"Hãy mở một bài hát trên Spotify rồi thử lại."];
        return;
    }
    NSDictionary *metadata = @{@"trackId": track, @"uri": shown.uri, @"title": shown.title, @"artists": @[shown.artist]};
    NSDictionary *record = SGLibraryOriginalFromLines(metadata, SGKaraokeLinesForTrack(track), SGLyricsCreditFor(track));
    if (!record) {
        [self alert:@"Chưa tải được lời" message:@"Hãy mở lời bài hát trong trình phát rồi thử lưu lại."];
        return;
    }
    _busy = YES;
    [self updateMenu];
    dispatch_async(SGLibraryQueue(), ^{
        SGLibraryStore *store = SGLibraryLocalStore();
        NSDictionary *saved = [store track:track error:nil];
        BOOL success = SGLibraryHasNamedLyrics(saved) || [store save:record error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (success) {
                [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
                [self alert:@"Đã lưu bài" message:shown.title];
            } else {
                [self alert:@"Không lưu được bài" message:@"Không ghi được lời bài hát vào thư viện."];
            }
            [self updateMenu];
        });
    });
}

- (void)selectAll {
    [_selected addObjectsFromArray:[_all valueForKey:@"trackId"]];
    [self.tableView reloadData];
    [self updateStatus];
}

- (void)clearSelection {
    [_selected removeAllObjects];
    [self.tableView reloadData];
    [self updateStatus];
}

- (void)exportOffline {
    if (_busy || _export) return;
    _busy = YES;
    [self updateMenu];
    dispatch_async(SGLibraryQueue(), ^{
        NSError *error;
        NSURL *folder = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSURL *url = [folder URLByAppendingPathComponent:@"Vitrine_Loi_Offline.zip"];
        BOOL ok = [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]
            && SGLibraryExportOfflineArchive(url, &error);
        if (!ok) [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (!ok) {
                [self updateMenu];
                [self alert:@"Xuất không thành công" message:error.localizedDescription ?: @"Không tạo được gói lời offline."];
                return;
            }
            self->_export = folder;
            [self updateMenu];
            UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
            picker.delegate = self;
            [self presentViewController:picker animated:YES completion:nil];
        });
    });
}

- (void)exportSelected { [self exportIDs:_selected.allObjects]; }
- (void)exportAll { [self exportIDs:[_all valueForKey:@"trackId"]]; }

- (void)exportIDs:(NSArray *)ids {
    if (_busy || !ids.count || SGLibraryScanner.shared.isRunning) return;
    _busy = YES;
    NSString *language = SGLyricsTranslationTarget();
    [self updateMenu];
    dispatch_async(SGLibraryQueue(), ^{
        NSError *error;
        NSURL *folder = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSString *name = ids.count == 1 ? [ids.firstObject stringByAppendingString:@".json"] : @"Vitrine_Ban_Dich.zip";
        NSURL *url = [folder URLByAppendingPathComponent:name];
        BOOL ok = [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error] &&
            [SGLibraryLocalStore() exportIDs:ids toURL:url translations:^NSDictionary *(NSString *trackID) {
                return SGLyricsSavedTranslationText(trackID, language);
            } orderedTranslations:^NSArray *(NSDictionary *record) {
                NSArray<NSNumber *> *order;
                NSArray *lines = SGLibraryTranslationLines(record, &order);
                NSArray *translations = SGLyricsResolvedSavedTranslations(record[@"trackId"], language, lines);
                SGLyricsSyncSavedTranslation(record[@"trackId"], language, lines);
                if (lines.count != order.count || order.count != [record[@"lines"] count]) return nil;
                NSMutableArray *document = [NSMutableArray arrayWithCapacity:order.count];
                for (NSUInteger i = 0; i < order.count; i++) [document addObject:NSNull.null];
                for (NSUInteger i = 0; i < order.count; i++) {
                    SGKaraokeLine *line = lines[i];
                    id main = translations.count == lines.count ? translations[i] : NSNull.null;
                    if (line.backing.translation.length)
                        document[order[i].unsignedIntegerValue] = @{@"translation": main, @"backingTranslation": line.backing.translation};
                    else document[order[i].unsignedIntegerValue] = main;
                }
                return document;
            } error:&error];
        if (!ok) [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            [self updateMenu];
            if (!ok) {
                NSString *message = [error.domain isEqual:SGLibraryErrorDomain] ? error.localizedDescription : @"Không thể tạo tệp lời bài hát.";
                [self alert:@"Xuất không thành công" message:message];
                return;
            }
            self->_export = folder;
            UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
            picker.delegate = self;
            [self presentViewController:picker animated:YES completion:nil];
        });
    });
}

- (void)pickImport {
    if (_busy || _export) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeJSON, UTTypeZIP] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)cleanupExport {
    NSURL *folder = _export;
    _export = nil;
    [self updateMenu];
    if (folder) dispatch_async(SGLibraryQueue(), ^{ [NSFileManager.defaultManager removeItemAtURL:folder error:nil]; });
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self cleanupExport]; }

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (_export) {
        [self cleanupExport];
        return;
    }
    NSURL *url = urls.firstObject;
    if (!url || _busy) return;
    _busy = YES;
    [self updateMenu];
    dispatch_async(SGLibraryQueue(), ^{
        BOOL accessed = [url startAccessingSecurityScopedResource];
        NSError *error;
        BOOL offline = NO;
        NSDictionary *report = SGLibraryImportOfflineArchive(url, &offline, &error);
        if (!offline) report = [SGLibraryLocalStore() importURL:url error:&error];
        if (accessed) [url stopAccessingSecurityScopedResource];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            [self updateMenu];
            if (!report) {
                NSString *message = [error.domain isEqualToString:@"SpotifySYNA.LyricsLibrary"] ? error.localizedDescription : @"Không đọc được tệp đã chọn.";
                [self alert:@"Nhập không thành công" message:message];
                return;
            }
            [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
            NSString *details = [report[@"details"] componentsJoinedByString:@"\n"];
            NSString *format = offline ? @"Lời %@ bài · %@ tệp bản dịch · Lỗi %@%@%@" :
                @"Đã nhập %@ · Đã dịch %@ · Lỗi %@%@%@";
            [self alert:@"Kết quả nhập" message:[NSString stringWithFormat:format,
                report[@"imported"], report[@"translated"], report[@"errors"], details.length ? @"\n\n" : @"", details]];
        });
    });
}

- (void)confirmDelete {
    if (_busy || !_selected.count || SGLibraryScanner.shared.isRunning) return;
    NSArray *ids = _selected.allObjects;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Xóa lời đã lưu?"
        message:@"Chỉ xóa dữ liệu lời trên thiết bị. Các bài vẫn nằm trong Bài hát đã thích của Spotify."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Xóa" style:UIAlertActionStyleDestructive handler:^(__kindof UIAlertAction *action) {
        self->_busy = YES;
        [self updateMenu];
        dispatch_async(SGLibraryQueue(), ^{
            NSUInteger removed = 0;
            for (NSString *trackID in ids) if ([SGLibraryLocalStore() remove:trackID error:nil]) removed++;
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_busy = NO;
                [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
                [self alert:@"Kết quả xóa" message:[NSString stringWithFormat:@"Đã xóa %lu/%lu mục.",
                    (unsigned long)removed, (unsigned long)ids.count]];
            });
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _visible.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"track"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"track"];
    NSDictionary *track = _visible[indexPath.row];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = [track[@"title"] length] ? track[@"title"] : track[@"trackId"];
    NSString *artists = [track[@"artists"] componentsJoinedByString:@", "];
    content.secondaryText = artists.length ? [NSString stringWithFormat:@"%@ · %@", artists, statusTitle(track[@"status"])] : statusTitle(track[@"status"]);
    cell.contentConfiguration = content;
    cell.accessoryType = [_selected containsObject:track[@"trackId"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *trackID = _visible[indexPath.row][@"trackId"];
    if ([_selected containsObject:trackID]) [_selected removeObject:trackID];
    else [_selected addObject:trackID];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self updateStatus];
}
@end

UIViewController *SGLyricsLibraryPage(void) { return [[SGLibraryPage alloc] initWithStyle:UITableViewStyleInsetGrouped]; }

@interface SGLibraryLineEditPage : UIViewController
@property (nonatomic, copy) NSString *originalText, *translationText;
@property (nonatomic, copy) void (^saveText)(NSString *value);
@end
@implementation SGLibraryLineEditPage {
    UITextView *_input;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Sửa câu dịch";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Hủy" style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStylePlain target:self action:@selector(save)];
    UILabel *source = [UILabel new];
    source.text = _originalText;
    source.numberOfLines = 0;
    source.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    source.textColor = UIColor.secondaryLabelColor;
    [source setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisVertical];
    _input = [UITextView new];
    _input.text = _translationText ?: @"";
    _input.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle3];
    _input.adjustsFontForContentSizeCategory = YES;
    _input.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _input.layer.cornerRadius = 14;
    _input.textContainerInset = UIEdgeInsetsMake(14, 14, 14, 14);
    _input.accessibilityLabel = @"Bản dịch";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[source, _input]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:18],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-16],
    ]];
    NSLayoutConstraint *minimum = [_input.heightAnchor constraintGreaterThanOrEqualToConstant:100];
    minimum.priority = UILayoutPriorityDefaultHigh;
    minimum.active = YES;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_input becomeFirstResponder];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)save {
    if (!_saveText) return;
    if (_input.text.length > 12000) {
        SGChatGPTPresentResult(self, @"Sửa câu dịch", @"Bản dịch dài quá 12.000 ký tự.");
        return;
    }
    _saveText(_input.text ?: @"");
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface SGLibraryTranslationEditor : SGPage
@property (nonatomic, copy) NSString *track, *songTitle, *language;
@property (nonatomic, copy) NSArray<SGKaraokeLine *> *original;
@end

@implementation SGLibraryTranslationEditor {
    NSArray<SGKaraokeLine *> *_lines;
    NSTimer *_timer;
    NSInteger _active, _position, _word;
    BOOL _follow;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chỉnh sửa bản dịch";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStylePlain
        target:self action:@selector(close)];
    self.navigationItem.leftBarButtonItem.tintColor = UIColor.labelColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"location.fill"] style:UIBarButtonItemStylePlain target:self action:@selector(follow)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Về câu đang phát";
    _active = _word = _position = -1;
    _follow = YES;
    [self reloadTranslations];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_timer invalidate];
    [self tick];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:.12 repeats:YES block:^(__unused NSTimer *timer) { [weakSelf tick]; }];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}
- (void)dealloc { [_timer invalidate]; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView { _follow = NO; }
- (void)follow {
    _follow = YES;
    [self tick];
    if (_active >= 0 && _active < (NSInteger)_lines.count)
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_active inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}
- (void)tick {
    if (self.presentedViewController) return;
    NSInteger position = [_track isEqual:SGKaraokePlayingTrack()] ? SGKaraokePositionMs() : -1;
    NSInteger active = position >= 0 && SGKaraokeLinesTiming(_lines) != SGKaraokeTimingNone ?
        SGKaraokeLeadLine(_lines, position - SGKaraokeDelayMs()) : -1;
    _position = position < 0 ? -1 : position - SGKaraokeDelayMs();
    NSInteger word = -1;
    if (active >= 0 && _lines[active].timing == SGKaraokeTimingWords) {
        NSArray *words = _lines[active].words;
        for (NSUInteger i = 0; i < words.count; i++) {
            SGKaraokeWord *entry = words[i];
            if (entry.start <= _position) word = i;
        }
    }
    NSInteger old = _active;
    if (old == active && _word == word) return;
    _active = active;
    _word = word;
    NSMutableArray *changed = [NSMutableArray array];
    if (old >= 0 && old < (NSInteger)_lines.count) [changed addObject:[NSIndexPath indexPathForRow:old inSection:0]];
    if (active >= 0 && active != old) [changed addObject:[NSIndexPath indexPathForRow:active inSection:0]];
    // Update only visible cells, without reloading the list or interrupting scrolling.
    for (NSIndexPath *path in changed) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:path];
        if (cell) [self configureCell:cell path:path];
    }
    if (_follow && active >= 0 && active != old && !self.tableView.dragging && !self.tableView.decelerating)
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:active inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)reloadTranslations {
    _lines = [[NSArray alloc] initWithArray:_original copyItems:YES];
    SGLyricsSyncSavedTranslation(_track, _language, _lines);
    [self.tableView reloadData];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return _songTitle; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _lines.count; }

- (BOOL)canEdit:(SGKaraokeLine *)line {
    NSString *text = SGKaraokeLineText(line);
    return text.length && [text rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
}

- (void)configureCell:(UITableViewCell *)cell path:(NSIndexPath *)path {
    SGKaraokeLine *line = _lines[path.row];
    BOOL editable = [self canEdit:line], active = path.row == _active;
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    NSMutableAttributedString *display = [NSMutableAttributedString new];
    if (line.timing != SGKaraokeTimingNone) {
        NSInteger second = MAX(0, line.start / 1000);
        NSString *stamp = [NSString stringWithFormat:@"%02ld:%02ld  ", (long)(second / 60), (long)(second % 60)];
        [display appendAttributedString:[[NSAttributedString alloc] initWithString:stamp attributes:@{NSForegroundColorAttributeName:UIColor.secondaryLabelColor}]];
    }
    for (NSUInteger i = 0; i < line.words.count; i++) {
        SGKaraokeWord *word = line.words[i];
        UIColor *color = !active ? UIColor.labelColor : line.timing == SGKaraokeTimingWords && (NSInteger)i > _word ? UIColor.secondaryLabelColor : UIColor.systemGreenColor;
        NSString *part = [NSString stringWithFormat:@"%@%@", i && !word.joined ? @" " : @"", word.text ?: @""];
        [display appendAttributedString:[[NSAttributedString alloc] initWithString:part attributes:@{NSForegroundColorAttributeName:color}]];
    }
    content.attributedText = display;
    content.secondaryText = line.translation ?: (editable ? @"Chạm để nhập bản dịch" : nil);
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    cell.selectionStyle = editable ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessoryType = editable ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"editTranslation"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"editTranslation"];
    [self configureCell:cell path:path];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    SGKaraokeLine *line = _lines[path.row];
    if (![self canEdit:line]) return;
    _follow = NO;
    SGLibraryLineEditPage *editor = [SGLibraryLineEditPage new];
    editor.originalText = SGKaraokeLineText(line);
    editor.translationText = line.translation;
    __weak typeof(self) weakSelf = self;
    NSUInteger index = path.row;
    editor.saveText = ^(NSString *text) {
        SGLibraryTranslationEditor *self = weakSelf;
        if (!self) return;
        SGLyricsEditSavedLine(self.track, self.language, self.original, index, text, ^(BOOL saved) {
            if (saved) [self reloadTranslations];
            else SGChatGPTPresentResult(self, @"Chỉnh sửa bản dịch", @"Không lưu được câu dịch trên iPhone.");
        });
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    SGPresentDark(nav);
    [self presentViewController:nav animated:YES completion:nil];
}
@end

void SGLibraryEditPlayingTranslation(NSString *track) {
    if (![track isEqual:SGKaraokePlayingTrack()]) return;
    NSArray *lines = SGKaraokeLinesForTrack(track);
    NSDictionary *record = [SGLibraryLocalStore() track:track error:nil];
    if (!lines.count) lines = SGLibraryTranslationLines(record, NULL);
    if (!lines.count) return;
    SGLibraryTranslationEditor *editor = [[SGLibraryTranslationEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.track = track;
    editor.songTitle = record[@"title"];
    editor.language = SGLyricsTranslationTarget();
    editor.original = [[NSArray alloc] initWithArray:lines copyItems:YES];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    SGPresentDark(nav);
    [SGTopController() presentViewController:nav animated:YES completion:nil];
}

@interface SGLibraryPlayingPage : SGPage
@end

@implementation SGLibraryPlayingPage {
    NSTimer *_timer;
    NSString *_track;
    NSDictionary *_song;
    NSArray<SGKaraokeLine *> *_lines;
    NSInteger _active;
    NSString *_autoTrack, *_translatingTrack;
    NSUInteger _revision;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lời của bài đang phát";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain
        target:self action:@selector(toggle)];
    _active = -1;
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain
            target:self action:@selector(close)];
    }
    [self updateToggle];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(libraryChanged:) name:SGLibraryDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(translationChanged:) name:SGLyricsTranslationsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:SGChatGPTAccountDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:SGChatGPTPlayerJobDidChange object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tick];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { [weakSelf tick]; }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)libraryChanged:(NSNotification *)notification { [self reloadLyrics]; }
- (void)accountChanged:(NSNotification *)notification { [self updateToggle]; }
- (void)translationChanged:(NSNotification *)notification {
    if (notification.object && ![notification.object isEqual:_track]) return;
    [self reloadLyrics];
}

- (void)updateToggle {
    UIBarButtonItem *toggle = [[UIBarButtonItem alloc] initWithTitle:SGL(SGLibraryShowsTranslation() ? @"Show original" : @"Show translation")
        style:UIBarButtonItemStylePlain target:self action:@selector(toggle)];
    NSString *language = SGLyricsTranslationTarget();
    SGChatGPTPlayerJobState state = SGChatGPTPlayerState(_track, language);
    if (_track.length && _lines.count && ((SGChatGPTChosen() && SGAITranslatorReady()) || state != SGChatGPTPlayerIdle)) {
        BOOL translated = SGKaraokeHasTranslations(_lines);
        NSString *track = _track;
        __weak typeof(self) weakSelf = self;
        NSMutableArray *actions = [NSMutableArray array];
        if (state == SGChatGPTPlayerPending) {
            [actions addObject:[UIAction actionWithTitle:@"Tiếp tục dịch" image:[UIImage systemImageNamed:@"play"] identifier:nil
                handler:^(__unused UIAction *action) { SGChatGPTResumePlayerJob(track, language); }]];
        }
        BOOL cancel = state != SGChatGPTPlayerIdle || [_translatingTrack isEqual:track];
        UIAction *translate = [UIAction actionWithTitle:SGL(cancel ? @"Cancel translation" : translated ? @"Retranslate with ChatGPT" : @"Translate with ChatGPT")
            image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(UIAction *action) {
            SGLibraryPlayingPage *self = weakSelf;
            if (!self) return;
            if (cancel) SGChatGPTCancelPlayerJob(track, language);
            else if (translated) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    SGChatGPTConfirmRetranslation(weakSelf, ^{
                        SGLibraryPlayingPage *page = weakSelf;
                        if (page && [page->_track isEqual:track]) [page translate:SGChatGPTRetranslate];
                    });
                });
            } else [self translate:SGChatGPTManual];
        }];
        NSDictionary *saved = SGChatGPTSavedRecord(_track, SGLyricsTranslationTarget());
        if (!cancel && saved && !SGChatGPTSavedUsesPrompt(saved[@"metadata"], SGChatGPTCurrentPrompt()))
            translate.subtitle = SGL(@"Previous translation settings");
        [actions addObject:translate];
        UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:
            state == SGChatGPTPlayerRunning ? @"hourglass" : @"translate"] menu:[UIMenu menuWithChildren:actions]];
        self.navigationItem.rightBarButtonItems = @[item, toggle];
    } else self.navigationItem.rightBarButtonItems = @[toggle];
}

- (void)translate:(SGChatGPTTranslationMode)mode {
    if ([_translatingTrack isEqual:_track] || !_track.length || !_lines.count) return;
    NSString *track = _track, *language = SGLyricsTranslationTarget();
    NSArray *asked = _lines;
    _translatingTrack = track;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGLibraryShowTranslationKey];
    [self updateToggle];
    __weak typeof(self) weakSelf = self;
    SGChatGPTTranslate(track, asked, language, _song, mode,
        ^(NSArray *translated, SGTranslationSource *source, NSError *error) {
        SGLibraryPlayingPage *self = weakSelf;
        if (!self) return;
        if ([self->_translatingTrack isEqual:track]) self->_translatingTrack = nil;
        if (translated && self->_lines == asked && [self->_track isEqual:track] && [language isEqual:SGLyricsTranslationTarget()]) {
            SGChatGPTApplyTranslation(asked, translated);
            if (SGChatGPTSaveEnabled()) SGLyricsSyncSavedTranslation(track, language, asked);
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGLibraryShowTranslationKey];
            [self.tableView reloadData];
        } else if (error && mode != SGChatGPTAutomatic && error.code != SGChatGPTCancelled) {
            SGChatGPTPresentResult(self, @"ChatGPT Account", SGChatGPTErrorText(error));
        }
        [self updateToggle];
    });
}

- (void)toggle {
    [NSUserDefaults.standardUserDefaults setBool:!SGLibraryShowsTranslation() forKey:SGLibraryShowTranslationKey];
    [self updateToggle];
    [self.tableView reloadData];
}

- (void)reloadLyrics {
    NSString *track = _track;
    NSUInteger revision = ++_revision;
    NSString *language = SGLyricsTranslationTarget();
    BOOL chatGPT = SGChatGPTChosen();
    dispatch_async(SGLibraryQueue(), ^{
        NSDictionary *song = [SGLibraryLocalStore() track:track error:nil];
        NSArray *lines = chatGPT || SGChatGPTSavedRecord(track, language) ?
            SGLibraryTranslationLines(song, NULL) : SGLibraryKaraokeLines(song);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (revision != self->_revision) return;
            self->_song = song;
            NSArray *chosen = lines ?: SGKaraokeLinesForTrack(track);
            self->_lines = [[NSArray alloc] initWithArray:chosen ?: @[] copyItems:YES];
            SGLyricsSyncSavedTranslation(track, SGLyricsTranslationTarget(), self->_lines);
            self->_active = -1;
            [self updateToggle];
            [self.tableView reloadData];
            [self tick];
            if (track.length && self.viewIfLoaded.window && self->_lines.count && ![self->_autoTrack isEqual:track] &&
                SGChatGPTAutoEnabled() &&
                SGChatGPTPlayerState(track, language) == SGChatGPTPlayerIdle &&
                (SGKaraokeInAnotherLanguage(self->_lines, language) || SGVietnameseTranslationTarget(language) || SGHidden(SGKeyLyricsTranslateEverySong)) &&
                SGChatGPTAutoNeedsTranslation(track, self->_lines, language)) {
                self->_autoTrack = track;
                [self translate:SGChatGPTAutomatic];
            }
        });
    });
}

- (void)tick {
    NSString *current = SGKaraokePlayingTrack();
    if (current != _track && ![current isEqual:_track]) {
        _track = current;
        _autoTrack = nil;
        _song = nil;
        _lines = nil;
        [self.tableView reloadData];
        [self reloadLyrics];
        return;
    }
    if (SGKaraokeLinesTiming(_lines) == SGKaraokeTimingNone) return;
    NSInteger time = SGKaraokePositionMs();
    NSInteger active = time < 0 ? -1 : SGKaraokeLeadLine(_lines, time - SGKaraokeDelayMs());
    if (active == _active) return;
    _active = active;
    [self.tableView reloadData];
    if (active >= 0 && !self.tableView.dragging && !self.tableView.decelerating)
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:active inSection:0]
                            atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(_lines.count, 1u); }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!SGLibraryHasNamedLyrics(_song)) return nil;
    return [NSString stringWithFormat:@"%@ · %@", _song[@"title"], [_song[@"artists"] componentsJoinedByString:@", "]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"line"];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    SGKaraokeLine *line = _lines.count ? _lines[indexPath.row] : nil;
    content.text = line ? SGKaraokeLineText(line) : @"Thư viện chưa có lời cho bài đang phát.";
    content.secondaryText = SGLibraryShowsTranslation() ? line.translation : nil;
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    content.textProperties.color = line && indexPath.row == _active ? UIColor.systemGreenColor : UIColor.labelColor;
    cell.contentConfiguration = content;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}
@end

UIViewController *SGLibraryPlayingLyricsPage(void) { return [[SGLibraryPlayingPage alloc] initWithStyle:UITableViewStyleInsetGrouped]; }
