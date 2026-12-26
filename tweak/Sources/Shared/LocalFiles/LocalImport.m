#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "LocalFiles.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <PhotosUI/PhotosUI.h>

static NSString *const kVideoFiles = @"spotifyglass.localFiles.videoArtwork";
static NSURL *legacyVideoFolder(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Vitrine/LocalArtwork" isDirectory:YES];
}
static NSURL *videoFolder(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Vitrine/Artwork" isDirectory:YES];
}
// Hash a bounded private copy. Reuse one file across tracks without relying on the source URL.
static NSString *videoDigest(NSURL *url) {
    NSInputStream *stream=[NSInputStream inputStreamWithURL:url]; if (!stream) return nil;
    CC_SHA256_CTX context; CC_SHA256_Init(&context);
    uint8_t buffer[64*1024]; [stream open]; unsigned long long total=0; NSInteger count;
    while ((count=[stream read:buffer maxLength:sizeof(buffer)])>0) {
        total+=(unsigned long long)count;
        if (total>100ULL*1024*1024) { [stream close]; return nil; }
        CC_SHA256_Update(&context,buffer,(CC_LONG)count);
    }
    [stream close]; if (count<0 || !total) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(digest,&context);
    NSMutableString *hex=[NSMutableString stringWithCapacity:64];
    for (NSUInteger i=0;i<sizeof(digest);i++) [hex appendFormat:@"%02x",digest[i]];
    return hex;
}
static NSString *storeVideo(NSURL *source, NSURL *directory, NSString *ext) {
    NSFileManager *fs=NSFileManager.defaultManager;
    NSURL *staged=[directory URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.%@",NSUUID.UUID.UUIDString,ext]];
    if (![fs copyItemAtURL:source toURL:staged error:nil]) return nil;
    NSString *digest=videoDigest(staged), *result=nil;
    if (digest && [[AVURLAsset URLAssetWithURL:staged options:nil] tracksWithMediaType:AVMediaTypeVideo].count) {
        for (NSString *ending in @[@"mp4",@"mov",@"m4v"]) {
            NSString *name=[digest stringByAppendingPathExtension:ending];
            NSURL *existing=[directory URLByAppendingPathComponent:name];
            if ([fs fileExistsAtPath:existing.path] && [videoDigest(existing) isEqualToString:digest]) { result=name; break; }
        }
        if (!result) {
            NSString *name=[digest stringByAppendingPathExtension:ext];
            if ([fs moveItemAtURL:staged toURL:[directory URLByAppendingPathComponent:name] error:nil]) result=name;
        }
    }
    [fs removeItemAtURL:staged error:nil]; return result;
}
NSURL *SGLocalFileVideoURL(NSString *uri) {
    if (!SGLocalFileIs(uri)) return nil;
    NSString *name = [NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles][SGLocalFilePersistentURI(uri)];
    if (![name isKindOfClass:NSString.class] || ![name isEqual:name.lastPathComponent] || !name.length || [name hasPrefix:@"."]) return nil;
    NSURL *url = [videoFolder() URLByAppendingPathComponent:name];
    if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) return url;
    NSURL *legacy=[legacyVideoFolder() URLByAppendingPathComponent:name];
    return [NSFileManager.defaultManager fileExistsAtPath:legacy.path] ? legacy : nil;
}
BOOL SGLocalFileAttachVideo(NSString *uri,NSURL *source) {
    if (!SGLocalFileIs(uri) || !source.isFileURL || ![@[@"mp4",@"mov",@"m4v"] containsObject:source.pathExtension.lowercaseString]) return NO;
    NSFileManager *fs=NSFileManager.defaultManager;
    if (![fs createDirectoryAtURL:videoFolder() withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSString *name=storeVideo(source,videoFolder(),source.pathExtension.lowercaseString);
    if (!name) return NO;
    NSMutableDictionary *files=[[NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles] mutableCopy]?:[NSMutableDictionary dictionary];
    files[SGLocalFilePersistentURI(uri)]=name;
    [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri]; });
    return YES;
}
void SGLocalFileReuseVideo(NSString *uri,NSString *sourceURI) {
    if (!SGLocalFileIs(uri) || !SGLocalFileVideoURL(sourceURI)) return;
    NSMutableDictionary *files=[[NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles] mutableCopy]?:[NSMutableDictionary dictionary];
    NSString *name=files[SGLocalFilePersistentURI(sourceURI)];
    if(!name)return;files[SGLocalFilePersistentURI(uri)]=name;
    [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri];
}
static void message(UIViewController *host, NSString *title, NSString *body) {
    UIViewController *front = SGTopController() ?: host;
    if (!front) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:body preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a); [front presentViewController:a animated:YES completion:nil];
}

@interface SGLocalImport : NSObject <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
@property (nonatomic, weak) UIViewController *host;
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic, strong) NSURL *temporaryPhoto;
- (void)importURLs:(NSArray<NSURL *> *)urls;
@end
static SGLocalImport *activeImport;

@implementation SGLocalImport
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider=results.firstObject.itemProvider;
    if (!provider) { if (activeImport==self) activeImport=nil; return; }
    [provider loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url,NSError *error) {
        NSURL *copy=nil; NSNumber *size=nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        if (url && size.unsignedLongLongValue>0 && size.unsignedLongLongValue<=100ULL*1024*1024) {
            NSURL *candidate=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@.%@",NSUUID.UUID.UUIDString,url.pathExtension.length?url.pathExtension:@"mov"]]];
            if ([NSFileManager.defaultManager copyItemAtURL:url toURL:candidate error:nil]) copy=candidate;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!copy) { if (activeImport==self) activeImport=nil; message(self.host,SGL(@"Personal video artwork"),SGL(@"Could not import file. Check format, size and access.")); return; }
            self.temporaryPhoto=copy; [self importURLs:@[copy]];
        });
    }];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { if (activeImport == self) activeImport = nil; }

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { [self importURLs:urls]; }
- (void)importURLs:(NSArray<NSURL *> *)urls {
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
                        if (uri) { videoName=storeVideo(input,directory,ext); if (videoName) success++; if (scoped) [input stopAccessingSecurityScopedResource]; break; }
                        NSString *name = input.lastPathComponent;
                        NSURL *target = [directory URLByAppendingPathComponent:name];
                        if ([fs fileExistsAtPath:target.path]) {
                            NSString *stem = name.stringByDeletingPathExtension;
                            name = [NSString stringWithFormat:@"%@-%@.%@",stem,[NSUUID.UUID.UUIDString substringToIndex:8],ext];
                            target = [directory URLByAppendingPathComponent:name];
                        }
                        if ([fs copyItemAtURL:input toURL:target error:nil]) {
                            SGLocalDefaultsApplyToAudio(target,YES);
                            success++;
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
                files[SGLocalFilePersistentURI(uri)] = videoName;
                [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
                [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri];
                if (old && ![files.allValues containsObject:old.lastPathComponent]) [fs removeItemAtURL:old error:nil];
                if (self.changed) self.changed();
            }
            if (self.temporaryPhoto) [fs removeItemAtURL:self.temporaryPhoto error:nil];
            if (activeImport == self) activeImport = nil;
            NSString *body = success ? (uri ? SGL(@"Personal video saved. Select Animated Artwork to play it.")
                : [NSString stringWithFormat:SGL(@"Imported %lu/%lu files into Spotify's folder. Enable local audio files in Spotify and reopen the library."),(unsigned long)success,(unsigned long)urls.count])
                : SGL(@"Could not import file. Check format, size and access.");
            message(self.host, uri ? @"Video artwork" : SGL(@"Import local music"), body);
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
static void photoPicker(UIViewController *presenter, NSString *uri, void (^changed)(void)) {
    if (!presenter || activeImport) return;
    SGLocalImport *delegate=[SGLocalImport new]; delegate.host=presenter; delegate.uri=uri; delegate.changed=changed; activeImport=delegate;
    PHPickerConfiguration *config=[[PHPickerConfiguration alloc] init];
    config.selectionLimit=1; config.filter=PHPickerFilter.videosFilter; config.preferredAssetRepresentationMode=PHPickerConfigurationAssetRepresentationModeCurrent;
    PHPickerViewController *photos=[[PHPickerViewController alloc] initWithConfiguration:config];
    photos.delegate=delegate; SGPresentDark(photos); [presenter presentViewController:photos animated:YES completion:nil];
}
void SGLocalFileImportAudio(UIViewController *presenter) { picker(presenter,nil,nil); }
void SGLocalFilePickVideo(UIViewController *presenter, NSString *uri, void (^changed)(void)) {
    if (!SGLocalFileIs(uri) || !presenter) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:SGL(@"Personal video artwork") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Choose from Files") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(), ^{ picker(SGTopController() ?: presenter,uri,changed); });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Choose from Photos") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(), ^{ photoPicker(SGTopController() ?: presenter,uri,changed); });
    }]];
    if (SGLocalFileVideoURL(uri)) [a addAction:[UIAlertAction actionWithTitle:SGL(@"Remove video") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        NSURL *old = SGLocalFileVideoURL(uri);
        NSMutableDictionary *files = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kVideoFiles] mutableCopy];
        [files removeObjectForKey:SGLocalFilePersistentURI(uri)]; [NSUserDefaults.standardUserDefaults setObject:files forKey:kVideoFiles];
        [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri];
        if (old && ![files.allValues containsObject:old.lastPathComponent]) [NSFileManager.defaultManager removeItemAtURL:old error:nil];
        if (changed) changed();
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a); [presenter presentViewController:a animated:YES completion:nil];
}

// A draft is a private map entry, not an audio track. Reusing names keeps the selected
// original assets alive until the editor commits or discards; no duplicate video is made.
static NSString *const kStillMap=@"spotifyglass.localFiles.staticArtwork";
static void artworkMapCopy(NSString *target,NSString *source,NSString *key) {
    NSString *to=SGLocalFilePersistentURI(target), *from=SGLocalFilePersistentURI(source);
    if (!to.length) return;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[defaults dictionaryForKey:key] mutableCopy]?:[NSMutableDictionary dictionary];
    NSString *name=from?map[from]:nil, *old=map[to];
    if ([name isEqual:old] || (!name && !old)) return;
    if(name) map[to]=name; else [map removeObjectForKey:to];
    [defaults setObject:map forKey:key];
    if (old.length && [old isEqual:old.lastPathComponent] && ![old hasPrefix:@"."] && ![map.allValues containsObject:old]) {
        [NSFileManager.defaultManager removeItemAtURL:[videoFolder() URLByAppendingPathComponent:old] error:nil];
    }
}
NSString *SGLocalFileArtworkDraft(NSString *uri) {
    if (!SGLocalFileIs(uri)) return nil;
    NSString *draft=[NSString stringWithFormat:@"spotify:local:::SYNA-R12-DRAFT-%@:0",NSUUID.UUID.UUIDString];
    artworkMapCopy(draft,uri,kVideoFiles); artworkMapCopy(draft,uri,kStillMap); return draft;
}
void SGLocalFileArtworkFinish(NSString *draft,NSString *uri,BOOL commit) {
    if (![draft hasPrefix:@"spotify:local:::SYNA-R12-DRAFT-"]) return;
    if (commit && SGLocalFileIs(uri)) {
        artworkMapCopy(uri,draft,kVideoFiles); artworkMapCopy(uri,draft,kStillMap);
        [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri];
        [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileEditsDidChangeNotification object:uri];
    }
    artworkMapCopy(draft,nil,kVideoFiles); artworkMapCopy(draft,nil,kStillMap);
}
void SGLocalFilePickArtwork(UIViewController *presenter,NSString *uri,void(^changed)(void)) {
    if (!presenter || !SGLocalFileIs(uri)) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Personal artwork") message:SGL(@"Choose a video or a photo, separate from the song cover.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Video artwork") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(),^{SGLocalFilePickVideo(presenter,uri,^{
            if(SGLocalFileVideoURL(uri)) artworkMapCopy(uri,nil,kStillMap);
            if(changed)changed();
        });});
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Photo artwork") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(),^{SGLocalFilePickStaticArtwork(presenter,uri,^{
            if(SGLocalFileStaticArtworkURL(uri)) artworkMapCopy(uri,nil,kVideoFiles);
            if(changed)changed();
        });});
    }]];
    if (SGLocalFileVideoURL(uri)||SGLocalFileStaticArtworkURL(uri)) [a addAction:[UIAlertAction actionWithTitle:SGL(@"Remove artwork") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){
        artworkMapCopy(uri,nil,kVideoFiles);artworkMapCopy(uri,nil,kStillMap);
        if(changed)changed();
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a); [presenter presentViewController:a animated:YES completion:nil];
}
