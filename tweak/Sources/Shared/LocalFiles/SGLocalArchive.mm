#import "Core/SGGlass.h"
#import "Core/SGLanguage.h"
// Private, user-selected local audio only; no access to Spotify's native download cache.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import "LocalFiles.h"
#import "LocalLyrics.h"
#import "SGLocalMetadata.h"
#import "SGLocalZIP.hpp"
#include <map>
#include <set>
using namespace SGLocalZIP;
static NSURL *docs() { return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject; }
static NSURL *scratch() {
    NSURL *dir=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"SYNA-archive-" stringByAppendingString:NSUUID.UUID.UUIDString]] isDirectory:YES];
    return [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]?dir:nil;
}
static NSString *hashFile(NSURL *url,uint64_t limit) {
    NSNumber *size=nil,*regular=nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil]; [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    if (!regular.boolValue || !size.unsignedLongLongValue || size.unsignedLongLongValue>limit) return nil;
    NSInputStream *in=[NSInputStream inputStreamWithURL:url]; if(!in)return nil;
    CC_SHA256_CTX context;CC_SHA256_Init(&context);uint8_t block[65536];NSInteger n=0;uint64_t total=0;[in open];
    while((n=[in read:block maxLength:sizeof(block)])>0){total+=n;if(total>limit){[in close];return nil;}CC_SHA256_Update(&context,block,(CC_LONG)n);}
    [in close];if(n<0||total!=size.unsignedLongLongValue)return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&context);
    NSMutableString *hex=[NSMutableString stringWithCapacity:64];for(NSUInteger i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];
    return hex;
}
static BOOL goodExt(NSString *ext){return [@[@"mp3",@"m4a",@"aac",@"wav",@"flac"] containsObject:ext.lowercaseString];}
static BOOL safeFileName(NSString *name){
    return [name isKindOfClass:NSString.class]&&name.length&&name.length<=240&&[name isEqual:name.lastPathComponent]&&![name hasPrefix:@"."]&&![name containsString:@"\\"]&&[name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location==NSNotFound&&goodExt(name.pathExtension);
}
static NSString *stringValue(id value){return [value isKindOfClass:NSString.class]?value:nil;}
static NSSet *ownedSet(){return [NSSet setWithArray:[SGLocalOwnedAudioFiles() valueForKey:@"path"]];}
static void alert(UIViewController *host,NSString *title,NSString *body){
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:body preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a);
    if(host.viewIfLoaded.window)[host presentViewController:a animated:YES completion:nil];
}
typedef std::vector<std::pair<std::string,std::string>> Files;
// Hash-indexed sidecars, validated before writing the manifest. Same content appears once.
static NSString *appendAsset(NSURL *url,NSString *folder,NSString *ext,uint64_t limit,NSMutableDictionary *hashes,Files &files){
    if(!url)return nil;
    NSString *digest=hashFile(url,limit);if(!digest)return nil;
    NSString *name=[NSString stringWithFormat:@"%@/%@.%@",folder,digest,ext];
    if(!hashes[name]){hashes[name]=digest;files.emplace_back(name.UTF8String,url.fileSystemRepresentation);}
    return name;
}
static NSURL *exportFiles(NSArray<NSURL *> *selected,NSURL *dir,NSString **problem){
    NSMutableDictionary *hashes=[NSMutableDictionary dictionary];NSMutableArray *records=[NSMutableArray array];Files members;
    NSSet *owned=ownedSet();NSMutableSet *selectedPaths=[NSMutableSet set];
    for(NSURL *url in selected){
        @autoreleasepool {
            if(![owned containsObject:url.path] || !safeFileName(url.lastPathComponent) || [selectedPaths containsObject:url.path]){*problem=SGL(@"The file changed or is outside the local music folder.");return nil;}
            [selectedPaths addObject:url.path];
            NSDictionary *tags=SGLocalReadMetadata(url);NSString *uri=SGLocalUniqueURIForFile(url,tags);
            if(!uri){*problem=SGL(@"Some tracks have conflicting identities or unreadable formats. Check titles and artists before export.");return nil;}
            NSDictionary *info=SGLocalFileInfo(uri);
            NSMutableDictionary *record=[@{@"filename":url.lastPathComponent,@"title":info[@"title"]?:tags[@"title"]?:@"",
                @"artist":info[@"artist"]?:tags[@"artist"]?:@"",@"album":info[@"album"]?:tags[@"album"]?:@""} mutableCopy];
            NSString *audio=[NSString stringWithFormat:@"audio/%@.%@",NSUUID.UUID.UUIDString,url.pathExtension.lowercaseString];
            NSString *digest=hashFile(url,MaxEntry);if(!digest){*problem=SGL(@"Cannot read audio.");return nil;}
            hashes[audio]=digest;record[@"audio"]=audio;members.emplace_back(audio.UTF8String,url.fileSystemRepresentation);
            NSString *coverPath=SGLocalFileCoverPath(SGLocalFileEditFor(uri));
            NSURL *cover=coverPath?[NSURL fileURLWithPath:coverPath]:nil;
            NSURL *video=SGLocalFileVideoURL(uri),*lyrics=SGLocalLyricsLinkedURL(uri),*still=SGLocalFileStaticArtworkURL(uri);
            for(NSDictionary *pair in @[@{@"url":cover?:NSNull.null,@"key":@"cover",@"ext":@"jpg",@"limit":@(12*1024*1024)},
                                     @{@"url":still?:NSNull.null,@"key":@"static",@"ext":@"jpg",@"limit":@(12*1024*1024)},
                                     @{@"url":video?:NSNull.null,@"key":@"video",@"ext":video.pathExtension.lowercaseString?:@"mp4",@"limit":@(100*1024*1024)},
                                     @{@"url":lyrics?:NSNull.null,@"key":@"lyrics",@"ext":@"lrc",@"limit":@(1024*1024)}]){
                if(pair[@"url"]==NSNull.null)continue;
                NSString *name=appendAsset(pair[@"url"],pair[@"key"],pair[@"ext"],[pair[@"limit"] unsignedLongLongValue],hashes,members);
                if(!name){*problem=SGL(@"Cannot read selected artwork or lyrics.");return nil;}record[pair[@"key"]]=name;
            }
            [records addObject:record];
        }
    }
    NSURL *manifest=[dir URLByAppendingPathComponent:@"manifest.json"];
    NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"format":@"SYNA.LocalMusic",@"version":@1,@"tracks":records,@"sha256":hashes} options:0 error:nil];
    if(!json.length||![json writeToURL:manifest atomically:YES]){*problem=SGL(@"Cannot create ZIP manifest.");return nil;}
    members.emplace_back("manifest.json",manifest.fileSystemRepresentation);
    NSURL *zip=[dir URLByAppendingPathComponent:@"Vitrine_Local_Music.zip"];
    if(!SGLocalZIP::write(zip.fileSystemRepresentation,members)){*problem=SGL(@"Cannot create ZIP (2 GiB maximum). Check available space.");return nil;}
    // Detect source modification between hashing and packing, never deliver a known mismatched manifest.
    for(auto &pair:members){
        if(pair.first=="manifest.json")continue;
        NSString *key=[NSString stringWithUTF8String:pair.first.c_str()];
        NSURL *url=[NSURL fileURLWithFileSystemRepresentation:pair.second.c_str() isDirectory:NO relativeToURL:nil];
        if(![hashFile(url,MaxEntry) isEqual:hashes[key]]){[NSFileManager.defaultManager removeItemAtURL:zip error:nil];*problem=SGL(@"Source file changed during export.");return nil;}
    }
    return zip;
}
static BOOL validRecord(id raw,NSDictionary *hashes){
    if(![raw isKindOfClass:NSDictionary.class])return NO;
    NSDictionary *r=raw;
    if(!safeFileName(r[@"filename"]) || ![stringValue(r[@"title"]) length])return NO;
    for(NSString *k in @[@"title",@"artist",@"album"])if(!stringValue(r[k])||[r[k] length]>1000)return NO;
    NSString *audio=stringValue(r[@"audio"]);
    if(![audio hasPrefix:@"audio/"]||!goodExt(audio.pathExtension)||![audio.pathExtension.lowercaseString isEqual:[r[@"filename"] pathExtension].lowercaseString]||!hashes[audio])return NO;
    for(NSString *k in @[@"cover",@"static",@"video",@"lyrics"]){
        if(!r[k])continue;NSString *member=stringValue(r[k]);
        if(![member hasPrefix:[k stringByAppendingString:@"/"]]||!hashes[member])return NO;
        NSString *ext=member.pathExtension.lowercaseString;
        if(((([k isEqual:@"cover"]||[k isEqual:@"static"]))&&![ext isEqual:@"jpg"])||([k isEqual:@"lyrics"]&&![ext isEqual:@"lrc"])||([k isEqual:@"video"]&&![@[@"mp4",@"mov",@"m4v"] containsObject:ext]))return NO;
    }
    return YES;
}
static NSArray *stagePackage(NSURL *zip,NSURL *dir,NSString **problem){
    std::vector<Entry> members;
    if(!SGLocalZIP::inspect(zip.fileSystemRepresentation,members)){*problem=SGL(@"Invalid ZIP or unsupported Synatify archive.");return nil;}
    std::map<std::string,Entry> entries;for(const Entry &e:members)entries.emplace(e.name,e);
    auto manifest=entries.find("manifest.json");if(manifest==entries.end()||manifest->second.size>2*1024*1024){*problem=SGL(@"Missing ZIP manifest.");return nil;}
    NSURL *json=[dir URLByAppendingPathComponent:@"manifest.json"];
    if(!SGLocalZIP::extract(zip.fileSystemRepresentation,manifest->second,json.fileSystemRepresentation)){*problem=SGL(@"Damaged manifest.");return nil;}
    NSData *manifestData=[NSData dataWithContentsOfURL:json];
    id data=manifestData?[NSJSONSerialization JSONObjectWithData:manifestData options:0 error:nil]:nil;
    if(![data isKindOfClass:NSDictionary.class]||![data[@"format"] isEqual:@"SYNA.LocalMusic"]||![data[@"version"] isEqual:@1]){*problem=SGL(@"Unsupported music archive version.");return nil;}
    NSArray *tracks=data[@"tracks"];NSDictionary *hashes=data[@"sha256"];
    if(![tracks isKindOfClass:NSArray.class]||!tracks.count||tracks.count>500||![hashes isKindOfClass:NSDictionary.class]||hashes.count+1!=entries.size()){*problem=SGL(@"Missing or oversized manifest data.");return nil;}
    NSMutableSet *expected=[NSMutableSet setWithObject:@"manifest.json"];
    NSMutableSet *audios=[NSMutableSet set];
    for(id r in tracks){if(!validRecord(r,hashes)||[audios containsObject:r[@"audio"]]){*problem=SGL(@"Invalid or duplicate track record.");return nil;}
        [audios addObject:r[@"audio"]];for(NSString *k in @[@"audio",@"cover",@"static",@"video",@"lyrics"])if(r[k])[expected addObject:r[k]];
    }
    if(expected.count!=entries.size()){*problem=SGL(@"ZIP contains undeclared entries.");return nil;}
    NSMutableDictionary *staged=[NSMutableDictionary dictionary];
    for(NSString *name in hashes){
        if(![name isKindOfClass:NSString.class]||![expected containsObject:name]||[name isEqual:@"manifest.json"]||![stringValue(hashes[name]) length]||[hashes[name] length]!=64){*problem=SGL(@"Invalid manifest hash.");return nil;}
        auto found=entries.find(name.UTF8String);if(found==entries.end()){*problem=SGL(@"Missing ZIP entry.");return nil;}
        uint64_t limit=([name hasPrefix:@"cover/"]||[name hasPrefix:@"static/"])?12*1024*1024:[name hasPrefix:@"video/"]?100*1024*1024:[name hasPrefix:@"lyrics/"]?1024*1024:MaxEntry;
        if(!found->second.size||found->second.size>limit){*problem=SGL(@"An entry exceeds the size limit.");return nil;}
        NSURL *target=[dir URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:name.pathExtension]];
        if(!SGLocalZIP::extract(zip.fileSystemRepresentation,found->second,target.fileSystemRepresentation)||![hashFile(target,limit) isEqual:hashes[name]]){*problem=SGL(@"Corrupt ZIP entry or mismatched hash.");return nil;}
        if(([name hasPrefix:@"cover/"]||[name hasPrefix:@"static/"])&&![UIImage imageWithContentsOfFile:target.path]){*problem=SGL(@"Invalid cover image.");return nil;}
        if([name hasPrefix:@"video/"]&&![[AVURLAsset URLAssetWithURL:target options:nil] tracksWithMediaType:AVMediaTypeVideo].count){*problem=SGL(@"Invalid video.");return nil;}
        if([name hasPrefix:@"audio/"]&&![[AVURLAsset URLAssetWithURL:target options:nil] tracksWithMediaType:AVMediaTypeAudio].count){*problem=SGL(@"Invalid audio.");return nil;}
        staged[name]=target;
    }
    NSMutableArray *result=[NSMutableArray array];
    for(NSDictionary *r in tracks){
        NSMutableDictionary *x=[r mutableCopy];
        for(NSString *key in @[@"audio",@"cover",@"static",@"video",@"lyrics"]) if(r[key])x[key]=staged[r[key]];
        x[@"hash"]=hashes[r[@"audio"]];[result addObject:x];
    }
    return result;
}
@interface SGLocalArchiveController : UITableViewController <UIDocumentPickerDelegate>
@property(nonatomic,copy) NSArray<NSURL *> *files;
@property(nonatomic,strong) NSMutableSet<NSURL *> *selection;
@property(nonatomic,weak) UIViewController *host;
@end
static SGLocalArchiveController *activeArchive;
@implementation SGLocalArchiveController
- (void)viewDidLoad{
    [super viewDidLoad];self.title=SGL(@"Export local music");self.selection=[NSMutableSet set];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItems=@[[[UIBarButtonItem alloc]initWithTitle:SGL(@"Export ZIP") style:UIBarButtonItemStyleDone target:self action:@selector(exportSelection)],[[UIBarButtonItem alloc]initWithTitle:SGL(@"All") style:UIBarButtonItemStylePlain target:self action:@selector(selectAll)]];
}
- (void)close{[self dismissViewControllerAnimated:YES completion:^{activeArchive=nil;}];}
- (void)selectAll{if(self.selection.count==self.files.count)[self.selection removeAllObjects];else [self.selection addObjectsFromArray:self.files];[self.tableView reloadData];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.files.count;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{
    UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSURL *url=self.files[indexPath.row];cell.textLabel.text=url.lastPathComponent;cell.textLabel.numberOfLines=2;
    cell.accessoryType=[self.selection containsObject:url]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];NSURL *url=self.files[indexPath.row];
    if([self.selection containsObject:url])[self.selection removeObject:url];else [self.selection addObject:url];[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)exportSelection {
    NSArray *selected=self.selection.allObjects;
    if(!selected.count||selected.count>500){alert(self,SGL(@"Export ZIP"),SGL(@"Choose 1 to 500 tracks."));return;}
    self.navigationItem.rightBarButtonItems.firstObject.enabled=NO;self.navigationItem.leftBarButtonItem.enabled=NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSURL *dir=scratch();NSString *problem=nil;NSURL *zip=dir?exportFiles(selected,dir,&problem):nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;self.navigationItem.leftBarButtonItem.enabled=YES;
            if(!zip){if(dir)[NSFileManager.defaultManager removeItemAtURL:dir error:nil];alert(self,SGL(@"Export ZIP"),problem?:SGL(@"Not enough space."));return;}
            UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[zip] applicationActivities:nil];
            share.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.firstObject;
            share.completionWithItemsHandler=^(__unused UIActivityType type,__unused BOOL done,__unused NSArray *returned,__unused NSError *err){[NSFileManager.defaultManager removeItemAtURL:dir error:nil];};
            [self presentViewController:share animated:YES completion:nil];
        });
    });
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller{activeArchive=nil;}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{
    NSURL *input=urls.firstObject;if(!input){activeArchive=nil;return;}
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSURL *dir=scratch();NSString *problem=nil;NSArray *records=nil;BOOL scoped=[input startAccessingSecurityScopedResource];
        NSNumber *bytes=nil;[input getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
        NSURL *copy=[dir URLByAppendingPathComponent:@"input.zip"];
        if(dir && bytes.unsignedLongLongValue>0 && bytes.unsignedLongLongValue<=MaxBytes && [NSFileManager.defaultManager copyItemAtURL:input toURL:copy error:nil])records=stagePackage(copy,dir,&problem);
        if(scoped)[input stopAccessingSecurityScopedResource];
        if(!records){if(dir)[NSFileManager.defaultManager removeItemAtURL:dir error:nil];dispatch_async(dispatch_get_main_queue(), ^{alert(self.host,SGL(@"Import ZIP"),problem?:SGL(@"Cannot read ZIP archive."));activeArchive=nil;});return;}
        // Existing user files are never overwritten. Byte-identical audio is skipped, preserving existing manual edits.
        NSMutableSet *existing=[NSMutableSet set];
        for(NSURL *url in SGLocalOwnedAudioFiles()){ @autoreleasepool{NSString *digest=hashFile(url,MaxEntry);if(digest)[existing addObject:digest];} }
        NSMutableArray *installed=[NSMutableArray array];NSUInteger duplicates=0,failed=0;
        for(NSDictionary *record in records){
            @autoreleasepool {
                if([existing containsObject:record[@"hash"]]){duplicates++;continue;}
                NSString *filename=record[@"filename"];NSURL *target=[docs() URLByAppendingPathComponent:filename];
                if([NSFileManager.defaultManager fileExistsAtPath:target.path])target=[docs() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@",NSUUID.UUID.UUIDString,filename.pathExtension]];
                if(![NSFileManager.defaultManager moveItemAtURL:record[@"audio"] toURL:target error:nil]){failed++;continue;}
                NSDictionary *tags=SGLocalReadMetadata(target);NSString *uri=SGLocalUniqueURIForFile(target,tags);
                if(!uri){[NSFileManager.defaultManager removeItemAtURL:target error:nil];failed++;continue;}
                NSMutableDictionary *result=[record mutableCopy];result[@"uri"]=uri;result[@"file"]=target;[installed addObject:result];[existing addObject:record[@"hash"]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUInteger incomplete=0;
            NSMutableDictionary *videoOwners=[NSMutableDictionary dictionary];
            for(NSDictionary *record in installed){
                NSString *uri=record[@"uri"];
                if(!SGLocalFileBindIdentity(uri,uri)){incomplete++;continue;}
                UIImage *cover=record[@"cover"]?[UIImage imageWithContentsOfFile:[record[@"cover"] path]]:nil;
                SGLocalFileSaveEdit(uri,@{@"title":record[@"title"],@"artist":record[@"artist"],@"album":record[@"album"]},cover ? SGLocalFileCoverData(cover) : nil,YES);
                BOOL ok=YES;if(record[@"static"]&&!SGLocalFileAttachStaticArtwork(uri,[UIImage imageWithContentsOfFile:[record[@"static"] path]]))ok=NO;
                if(record[@"video"]){
                    NSString *owner=videoOwners[record[@"video"]];
                    if(owner)SGLocalFileReuseVideo(uri,owner);
                    else if(SGLocalFileAttachVideo(uri,record[@"video"]))videoOwners[record[@"video"]]=uri;
                    else ok=NO;
                }
                if(record[@"lyrics"]&&!SGImportLRC(record[@"lyrics"],uri,nil))ok=NO;
                if(!ok)incomplete++;
            }
            [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
            alert(self.host,SGL(@"Import ZIP"),[NSString stringWithFormat:SGL(@"Imported %lu tracks, skipped %lu duplicates, %lu failed, %lu need artwork or lyrics review. Reopen Spotify to scan files."),(unsigned long)installed.count,(unsigned long)duplicates,(unsigned long)failed,(unsigned long)incomplete]);
            activeArchive=nil;
        });
    });
}
@end
void SGLocalFileArchiveExport(UIViewController *presenter){
    if(!presenter||activeArchive)return;SGLocalArchiveController *p=[[SGLocalArchiveController alloc]initWithStyle:UITableViewStyleInsetGrouped];p.files=SGLocalOwnedAudioFiles();p.host=presenter;activeArchive=p;
    UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:p];nav.modalPresentationStyle=UIModalPresentationFormSheet;nav.modalInPresentation=YES;SGPresentDark(nav);
    [presenter presentViewController:nav animated:YES completion:nil];
}
void SGLocalFileArchiveImport(UIViewController *presenter){
    if(!presenter||activeArchive)return;SGLocalArchiveController *p=[SGLocalArchiveController new];p.host=presenter;activeArchive=p;
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeZIP] asCopy:YES];picker.delegate=p;[presenter presentViewController:picker animated:YES completion:nil];
}
