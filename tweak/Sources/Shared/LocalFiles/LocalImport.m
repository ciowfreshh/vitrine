#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "LocalFiles.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AVFoundation/AVFoundation.h>

static NSString *const kVideoFiles = @"spotifyglass.localFiles.videoArtwork";
static NSURL *videoFolder(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Vitrine/LocalArtwork" isDirectory:YES];
}
NSURL *SGLocalFileVideoURL(NSString *uri) {
    if (!SGLocalFileIs(uri)) return nil;
    NSString *name = [NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles][uri];
    if (![name isKindOfClass:NSString.class] || ![name isEqual:name.lastPathComponent] || !name.length) return nil;
    NSURL *url = [videoFolder() URLByAppendingPathComponent:name];
    return [NSFileManager.defaultManager fileExistsAtPath:url.path] ? url : nil;
}
static void message(UIViewController *host, NSString *title, NSString *body) {
    UIViewController *front = SGTopController() ?: host;
    if (!front) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:body preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a); [front presentViewController:a animated:YES completion:nil];
}

@interface SGLocalImport : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, weak) UIViewController *host;
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, copy) void (^changed)(void);
@end
static SGLocalImport *activeImport;

@implementation SGLocalImport
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { if (activeImport == self) activeImport = nil; }

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSString *uri = self.uri;
    if (!urls.count) { if (activeImport == self) activeImport = nil; return; }
    // A document picker opened as a copy provides ordinary local URLs. Security scope is
    // still accepted when a Files provider supplies one, and always balanced.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSUInteger success = 0;
        NSString *videoName = nil;
        NSFileManager *fs = NSFileManager.defaultManager;
        NSURL *directory = uri ? videoFolder() : [fs URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        if ([fs createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil]) {
            for (NSURL *input in urls) {
                BOOL scoped = [input startAccessingSecurityScopedResource];
                NSNumber *size = nil, *regular = nil;
                [input getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
                [input getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
                NSString *ext = input.pathExtension.lowercaseString;
                // Use formats supported by the local media engine; no video with audio is imported as audio.
                NSArray *extensions = uri ? @[@"mp4",@"mov",@"m4v"] : @[@"mp3",@"m4a",@"aac",@"wav",@"flac"];
                if (regular.boolValue && size.unsignedLongLongValue > 0 &&
                    size.unsignedLongLongValue <= (uri ? 100ULL : 500ULL)*1024*1024 && [extensions containsObject:ext]) {
                    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:input options:nil];
                    NSString *media = uri ? AVMediaTypeVideo : AVMediaTypeAudio;
                    if ([asset tracksWithMediaType:media].count) {
                        NSString *name = uri ? [NSString stringWithFormat:@"%@.%@",NSUUID.UUID.UUIDString,ext] : input.lastPathComponent;
                        NSURL *target = [directory URLByAppendingPathComponent:name];
                        if ([fs fileExistsAtPath:target.path]) {
                            NSString *stem = name.stringByDeletingPathExtension;
                            name = [NSString stringWithFormat:@"%@-%@.%@",stem,[NSUUID.UUID.UUIDString substringToIndex:8],ext];
                            target = [directory URLByAppendingPathComponent:name];
                        }
                        if ([fs copyItemAtURL:input toURL:target error:nil]) {
                            success++;
                            if (uri) videoName = name;
                        }
                    }
                }
                if (scoped) [input stopAccessingSecurityScopedResource];
                if (uri && success) break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (uri && videoName) {
                NSURL *old = SGLocalFileVideoURL(uri);
                NSMutableDictionary *files = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles] mutableCopy] ?: [NSMutableDictionary dictionary];
                files[uri] = videoName;
                [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
                if (old) [fs removeItemAtURL:old error:nil];
                if (self.changed) self.changed();
            }
            if (activeImport == self) activeImport = nil;
            NSString *body = success ? (uri ? @"Đã lưu video cá nhân. Chọn chế độ ảnh bìa động để phát."
                : [NSString stringWithFormat:@"Đã nhập %lu/%lu file vào thư mục Spotify. Bật Nhạc cục bộ trong Spotify và mở lại thư viện để Spotify nhận file.",(unsigned long)success,(unsigned long)urls.count])
                : @"Không nhập được file. Kiểm tra định dạng, dung lượng và quyền truy cập.";
            message(self.host, uri ? @"Video artwork" : @"Nhập nhạc cục bộ", body);
        });
    });
}
@end
static void picker(UIViewController *presenter, NSString *uri, void (^changed)(void)) {
    if (!presenter || activeImport) return;
    SGLocalImport *delegate = [SGLocalImport new];
    delegate.host = presenter; delegate.uri = uri; delegate.changed = changed;
    activeImport = delegate;
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[uri ? UTTypeMovie : UTTypeAudio] asCopy:YES];
    p.delegate = delegate; p.allowsMultipleSelection = uri == nil;
    SGPresentDark(p); [presenter presentViewController:p animated:YES completion:nil];
}
void SGLocalFileImportAudio(UIViewController *presenter) { picker(presenter,nil,nil); }
void SGLocalFilePickVideo(UIViewController *presenter, NSString *uri, void (^changed)(void)) {
    if (!SGLocalFileIs(uri) || !presenter) return;
    if (!SGLocalFileVideoURL(uri)) { picker(presenter,uri,changed); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Video artwork cá nhân" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Chọn video khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(), ^{ picker(SGTopController() ?: presenter,uri,changed); });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Gỡ video" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        NSURL *old = SGLocalFileVideoURL(uri);
        NSMutableDictionary *files = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles] mutableCopy];
        [files removeObjectForKey:uri]; [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
        if (old) [NSFileManager.defaultManager removeItemAtURL:old error:nil];
        if (changed) changed();
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a); [presenter presentViewController:a animated:YES completion:nil];
}
