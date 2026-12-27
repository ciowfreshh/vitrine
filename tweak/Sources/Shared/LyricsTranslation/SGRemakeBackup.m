#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "SGRemake.h"
#import "SGChatGPTTranslation.h"
#import "LyricsTranslation.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/LyricsLibrary/SGLyricsLibrary.h"

static NSString *const destinationKey = @"synatify.backup.bookmark";
static NSString *const collectionKey = @"synatify.prompt.collection";
static NSString *const lastCopy = @"synatify.backup.result";
static NSUInteger generation;
static void present(UIAlertController *sheet) {
    UIViewController *host = SGTopController();
    sheet.popoverPresentationController.sourceView = host.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds),CGRectGetMaxY(host.view.bounds)-50,1,1);
    SGPresentDark(sheet); [host presentViewController:sheet animated:YES completion:nil];
}
static UIAlertController *choices(NSString *name, NSString *message) {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(name) message:message preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    return sheet;
}
void SGRemakePrompts(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *bank = [prefs dictionaryForKey:collectionKey] ?: @{};
    NSString *current = SGChatGPTCurrentPrompt();
    UIAlertController *sheet = choices(@"Prompt collection",SGL(@"Save your current prompt by genre, then choose one to use for future songs."));
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Save current prompt") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIAlertController *edit = [UIAlertController alertControllerWithTitle:SGL(@"Save current prompt") message:nil preferredStyle:UIAlertControllerStyleAlert];
        [edit addTextFieldWithConfigurationHandler:^(UITextField *field){ field.placeholder = SGL(@"Genre or name"); }];
        [edit addAction:[UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *picked) {
            NSString *name = [edit.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!name.length || name.length > 80) return;
            NSMutableDictionary *updated = [bank mutableCopy];
            NSString *key = name;
            for (NSUInteger n=2; updated[key]; n++) key = [NSString stringWithFormat:@"%@ (%lu)",name,(unsigned long)n];
            updated[key] = current; [prefs setObject:updated forKey:collectionKey];
        }]];
        [edit addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        present(edit);
    }]];
    for (NSString *name in [bank.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if (![bank[name] isKindOfClass:NSString.class]) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:[bank[name] isEqual:current] ? [@"✓ " stringByAppendingString:name] : name
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *chosen) {
                UIAlertController *options = choices(name,nil);
                [options addAction:[UIAlertAction actionWithTitle:SGL(@"Use this prompt") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    [prefs setObject:bank[name] forKey:SGKeyAIPrompt];
                }]];
                [options addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                    NSMutableDictionary *updated = [bank mutableCopy]; [updated removeObjectForKey:name]; [prefs setObject:updated forKey:collectionKey];
                }]];
                present(options);
            }]];
    }
    present(sheet);
}

static BOOL copyArchive(NSURL *file, NSURL *folder, NSString *name) {
    NSURL *final = [folder URLByAppendingPathComponent:name];
    __block BOOL saved = NO;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateWritingItemAtURL:final options:NSFileCoordinatorWritingForReplacing error:nil byAccessor:^(NSURL *target) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *tmp = [folder URLByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (![fm copyItemAtURL:file toURL:tmp error:nil]) return;
        if ([fm fileExistsAtPath:target.path]) saved = [fm replaceItemAtURL:target withItemAtURL:tmp backupItemName:nil options:0 resultingItemURL:nil error:nil];
        else saved = [fm moveItemAtURL:tmp toURL:target error:nil];
        if (!saved) [fm removeItemAtURL:tmp error:nil];
    }];
    return saved;
}
static void backup(BOOL foreground) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSData *bookmark = [prefs dataForKey:destinationKey];
    if (!bookmark) return;
    NSArray *personal = SGPersonalAll();
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("synatify.remake.backups", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        BOOL stale = NO;
        NSURL *folder = [NSURL URLByResolvingBookmarkData:bookmark options:NSURLBookmarkResolutionWithoutUI relativeToURL:nil bookmarkDataIsStale:&stale error:nil];
        BOOL access = [folder startAccessingSecurityScopedResource];
        BOOL saved = NO;
        if (access && [bookmark isEqual:[prefs dataForKey:destinationKey]]) {
            if (stale) {
                NSData *updated = [folder bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
                if (updated) [prefs setObject:updated forKey:destinationKey];
            }
            NSURL *tmp = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
            NSFileManager *fm = NSFileManager.defaultManager;
            if ([fm createDirectoryAtURL:tmp withIntermediateDirectories:YES attributes:nil error:nil]) {
                NSString *day = [NSString stringWithFormat:@"%lld",(long long)(NSDate.date.timeIntervalSince1970/86400)];
                NSURL *zip = [tmp URLByAppendingPathComponent:@"Library.zip"];
                BOOL content = SGLibraryExportOfflineArchive(zip,nil);
                if (content) saved = copyArchive(zip,folder,[NSString stringWithFormat:@"Synatify-%@.zip",day]);
                if (personal.count) {
                    NSURL *file = [tmp URLByAppendingPathComponent:@"Personal.zip"];
                    BOOL ok = SGPersonalZip(file,SGPersonalEncode(personal)) &&
                        copyArchive(file,folder,[NSString stringWithFormat:@"Synatify-Personal-%@.zip",day]);
                    saved = ok && (saved || (!content && !SGSavedTranslationBackupNames().count));
                }
                [fm removeItemAtURL:tmp error:nil];
            }
        }
        if (access) [folder stopAccessingSecurityScopedResource];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *status = saved ? [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle] : SGL(@"Backup failed or no data");
            [prefs setObject:status forKey:lastCopy];
            if (foreground) SGShowNotice(SGTopController(),SGL(@"Automatic lyrics backup"),status);
        });
    });
}
void SGRemakeScheduleBackup(void) {
    if (![NSUserDefaults.standardUserDefaults dataForKey:destinationKey]) return;
    NSUInteger value = ++generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{ if (value == generation) backup(NO); });
}
@interface SGRemakeDestination : NSObject <UIDocumentPickerDelegate>
@end
@implementation SGRemakeDestination
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *folder = urls.firstObject;
    BOOL access = [folder startAccessingSecurityScopedResource];
    NSData *data = access ? [folder bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark includingResourceValuesForKeys:nil relativeToURL:nil error:nil] : nil;
    if (access) [folder stopAccessingSecurityScopedResource];
    if (data) { [NSUserDefaults.standardUserDefaults setObject:data forKey:destinationKey]; backup(YES); }
    else SGShowNotice(SGTopController(),SGL(@"Automatic lyrics backup"),SGL(@"Choose another folder."));
}
@end
void SGRemakeBackupSettings(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    BOOL enabled = [prefs dataForKey:destinationKey] != nil;
    UIAlertController *sheet = choices(@"Automatic lyrics backup",enabled ? [prefs stringForKey:lastCopy] : SGL(@"Choose a private folder in Files or iCloud Drive. ZIP files include personal lyrics and active translations."));
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Choose folder") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        static SGRemakeDestination *delegate;
        if (!delegate) delegate = [SGRemakeDestination new];
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
        picker.delegate = delegate;
        SGPresentDark(picker); [SGTopController() presentViewController:picker animated:YES completion:nil];
    }]];
    if (enabled) {
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Back up now") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { backup(YES); }]];
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Turn off") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [prefs removeObjectForKey:destinationKey]; [prefs removeObjectForKey:lastCopy]; generation++;
        }]];
    }
    present(sheet);
}
