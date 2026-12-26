// A private preset for newly imported local audio. Manual edits are not rewritten.
#import "Core/SGCore.h"
#import "LocalFiles.h"
#import "LocalLyrics.h"
#import "SGLocalMetadata.h"
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
static NSString *const kConfig=@"spotifyglass.localFiles.defaultProfile";
static NSString *const kStatic=@"spotifyglass.localFiles.staticArtwork";
static NSString *const kProfile=@"spotify:local:::SYNA-R11-DEFAULT-ARTWORK:0";
static NSURL *artFolder(void){
    return [[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Vitrine/Artwork" isDirectory:YES];
}
NSURL *SGLocalFileStaticArtworkURL(NSString *uri){
    NSString *root=SGLocalFilePersistentURI(uri);if(!root)return nil;
    NSString *name=[NSUserDefaults.standardUserDefaults dictionaryForKey:kStatic][root];
    if(![name isKindOfClass:NSString.class]||![name hasPrefix:@"static-"]||![name isEqual:name.lastPathComponent])return nil;
    NSURL *url=[artFolder() URLByAppendingPathComponent:name];
    return [NSFileManager.defaultManager fileExistsAtPath:url.path]?url:nil;
}
static void setStaticName(NSString *uri,NSString *name) {
    NSString *root=SGLocalFilePersistentURI(uri);if(!root)return;
    NSMutableDictionary *map=[[NSUserDefaults.standardUserDefaults dictionaryForKey:kStatic] mutableCopy]?:[NSMutableDictionary dictionary];
    NSURL *old=SGLocalFileStaticArtworkURL(uri);
    if(name)map[root]=name;else[map removeObjectForKey:root];
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kStatic];
    if(old&&![map.allValues containsObject:old.lastPathComponent])[NSFileManager.defaultManager removeItemAtURL:old error:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileEditsDidChangeNotification object:uri];
    [NSNotificationCenter.defaultCenter postNotificationName:SGLocalFileVideoDidChangeNotification object:uri];
}
BOOL SGLocalFileAttachStaticArtwork(NSString *uri,UIImage *image){
    if(!SGLocalFileIs(uri)||!image||image.size.width<=0||image.size.height<=0||image.size.width*image.size.height>50e6)return NO;
    CGFloat scale=MIN(1.0,1200.0/MAX(image.size.width,image.size.height));
    CGSize size=CGSizeMake(MAX(1,image.size.width*scale),MAX(1,image.size.height*scale));
    UIGraphicsImageRendererFormat *fmt=[UIGraphicsImageRendererFormat preferredFormat];fmt.scale=1;fmt.opaque=YES;
    UIImage *resized=[[[UIGraphicsImageRenderer alloc]initWithSize:size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx){[image drawInRect:(CGRect){CGPointZero,size}];}];
    NSData *data=UIImageJPEGRepresentation(resized,0.9);if(!data.length)return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
    NSMutableString *name=[NSMutableString stringWithString:@"static-"];for(NSUInteger i=0;i<sizeof(digest);i++)[name appendFormat:@"%02x",digest[i]];[name appendString:@".jpg"];
    if(![NSFileManager.defaultManager createDirectoryAtURL:artFolder() withIntermediateDirectories:YES attributes:nil error:nil])return NO;
    NSURL *target=[artFolder() URLByAppendingPathComponent:name];
    if(![NSFileManager.defaultManager fileExistsAtPath:target.path]&&![data writeToURL:target options:NSDataWritingAtomic error:nil])return NO;
    setStaticName(uri,name);return YES;
}
@interface SGLocalStaticPicker : NSObject <UIDocumentPickerDelegate,UIImagePickerControllerDelegate,UINavigationControllerDelegate>
@property(nonatomic,weak) UIViewController *presenter;
@property(nonatomic,copy) NSString *uri;
@property(nonatomic,copy) void(^changed)(void);
@end
static SGLocalStaticPicker *activeStatic;
@implementation SGLocalStaticPicker
- (void)complete:(UIImage *)image {
    if(image&&SGLocalFileAttachStaticArtwork(self.uri,image)){if(self.changed)self.changed();}
    activeStatic=nil;
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller{activeStatic=nil;}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{
    NSURL *url=urls.firstObject;BOOL scope=[url startAccessingSecurityScopedResource];NSNumber *size=nil;[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    UIImage *image=size.unsignedLongLongValue<=20*1024*1024?[UIImage imageWithContentsOfFile:url.path]:nil;
    if(scope)[url stopAccessingSecurityScopedResource];[self complete:image];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker{[picker dismissViewControllerAnimated:YES completion:nil];activeStatic=nil;}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info{
    UIImage *image=info[UIImagePickerControllerOriginalImage];[picker dismissViewControllerAnimated:YES completion:^{[self complete:image];}];
}
@end
void SGLocalFilePickStaticArtwork(UIViewController *presenter,NSString *uri,void(^changed)(void)){
    if(!presenter||!SGLocalFileIs(uri)||activeStatic)return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Static artwork") message:SGL(@"Personal artwork keeps your original cover.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Choose from Files") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(),^{SGLocalStaticPicker *p=[SGLocalStaticPicker new];p.presenter=presenter;p.uri=uri;p.changed=changed;activeStatic=p;UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];picker.delegate=p;[presenter presentViewController:picker animated:YES completion:nil];});
    }]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Choose from Photos") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(),^{SGLocalStaticPicker *p=[SGLocalStaticPicker new];p.presenter=presenter;p.uri=uri;p.changed=changed;activeStatic=p;UIImagePickerController *picker=[UIImagePickerController new];picker.sourceType=UIImagePickerControllerSourceTypePhotoLibrary;picker.delegate=p;[presenter presentViewController:picker animated:YES completion:nil];});
    }]];
    if(SGLocalFileStaticArtworkURL(uri))[a addAction:[UIAlertAction actionWithTitle:SGL(@"Remove static artwork") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){setStaticName(uri,nil);if(changed)changed();}]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];SGPresentDark(a);[presenter presentViewController:a animated:YES completion:nil];
}
// Called off-main after the app copies a new audio file. Return the original if the preset cannot be safely applied.
NSURL *SGLocalDefaultsApplyToAudio(NSURL *file,BOOL isNew){
    NSDictionary *config=[NSUserDefaults.standardUserDefaults dictionaryForKey:kConfig];
    if(![config[@"enabled"] boolValue])return file;
    NSDictionary *tags=SGLocalReadMetadata(file);NSString *old=SGLocalUniqueURIForFile(file,tags);
    if(!old)return file;
    if(!isNew&&(SGLocalFileEditFor(old)||SGLocalFileVideoURL(old)||SGLocalFileStaticArtworkURL(old)||SGImportedLRCLinkedTo(old)))return file;
    NSMutableDictionary *names=[@{@"title":tags[@"title"]?:@"",@"artist":tags[@"artist"]?:@"",@"album":tags[@"album"]?:@""} mutableCopy];
    if([config[@"filenameTitle"] boolValue])names[@"title"]=file.lastPathComponent.stringByDeletingPathExtension;
    for(NSString *key in @[@"artist",@"album"])if([config[key] length])names[key]=config[key];
    NSString *coverPath=SGLocalFileStaticArtworkURL(kProfile).path;
    UIImage *cover=([config[@"cover"] boolValue]&&coverPath)?[UIImage imageWithContentsOfFile:coverPath]:nil;
    BOOL edit=[config[@"filenameTitle"] boolValue]||[config[@"artist"] length]||[config[@"album"] length]||cover||SGEnabled(SGKeyLocalFileRenameDefault);
    NSURL *result=edit?SGLocalWriteMetadata(file,names,cover,cover?1:0,SGEnabled(SGKeyLocalFileRenameDefault),nil):file;
    if(!result)return file;
    NSString *uri=SGLocalUniqueURIForFile(result,SGLocalReadMetadata(result));if(!uri)return result;
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!SGLocalFileBindIdentity(old,uri))return;
        SGLocalFileSaveEdit(old,names,cover ? SGLocalFileCoverData(cover) : nil,YES);
        if([config[@"artwork"] boolValue]){
            NSURL *image=SGLocalFileStaticArtworkURL(kProfile);if(image)setStaticName(uri,image.lastPathComponent);
            SGLocalFileReuseVideo(uri,kProfile);
        }
    });
    return result;
}
@interface SGLocalDefaultsPage : UIViewController
@end
@implementation SGLocalDefaultsPage {
    UISwitch *_enable,*_filename,*_cover,*_artwork;UITextField *_artist,*_album;UILabel *_status;
}
- (void)viewDidLoad{
    [super viewDidLoad];self.title=SGL(@"Local music defaults");self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(saveAndClose)];
    NSDictionary *c=[NSUserDefaults.standardUserDefaults dictionaryForKey:kConfig];
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:scroll];
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=16;stack.translatesAutoresizingMaskIntoConstraints=NO;[scroll addSubview:stack];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],[scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],[stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],[stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],[stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],[stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]]];
    _enable=[self switchRow:SGL(@"Apply defaults to new imports") on:[c[@"enabled"] boolValue] stack:stack];
    _filename=[self switchRow:SGL(@"Use filename as title") on:[c[@"filenameTitle"] boolValue] stack:stack];
    _artist=[self field:SGL(@"Artist (leave blank to keep)") value:c[@"artist"] stack:stack];
    _album=[self field:SGL(@"Album (leave blank to keep)") value:c[@"album"] stack:stack];
    _cover=[self switchRow:SGL(@"Use preset photo as cover") on:[c[@"cover"] boolValue] stack:stack];
    _artwork=[self switchRow:SGL(@"Use preset photo or video artwork") on:[c[@"artwork"] boolValue] stack:stack];
    [stack addArrangedSubview:[self button:SGL(@"Choose preset photo") action:@selector(pickImage)]];
    [stack addArrangedSubview:[self button:SGL(@"Choose preset video") action:@selector(pickVideo)]];
    _status=[UILabel new];_status.numberOfLines=0;_status.textColor=UIColor.secondaryLabelColor;[stack addArrangedSubview:_status];[self updateStatus];
    [stack addArrangedSubview:[self button:SGL(@"Apply to existing tracks") action:@selector(applyExisting)]];
    UILabel *note=[UILabel new];note.numberOfLines=0;note.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];note.text=SGL(@"Defaults apply to new imports. Bulk changes skip recognized customizations and back up originals before editing tags.");[stack addArrangedSubview:note];
}
- (UISwitch *)switchRow:(NSString *)label on:(BOOL)on stack:(UIStackView *)stack{
    UILabel *l=[UILabel new];l.text=label;l.numberOfLines=0;UISwitch *s=[UISwitch new];s.on=on;[s setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];UIStackView *row=[[UIStackView alloc]initWithArrangedSubviews:@[l,s]];row.spacing=8;row.alignment=UIStackViewAlignmentCenter;[stack addArrangedSubview:row];return s;
}
- (UITextField *)field:(NSString *)placeholder value:(NSString *)value stack:(UIStackView *)stack {UITextField *f=[UITextField new];f.placeholder=placeholder;f.text=value;f.borderStyle=UITextBorderStyleRoundedRect;f.clearButtonMode=UITextFieldViewModeWhileEditing;[stack addArrangedSubview:f];return f;}
- (UIButton *)button:(NSString *)title action:(SEL)action{UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:title forState:UIControlStateNormal];[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];return b;}
- (void)updateStatus{_status.text=[NSString stringWithFormat:SGL(@"Photo: %@\nVideo: %@"),SGLocalFileStaticArtworkURL(kProfile)?SGL(@"Saved"):SGL(@"Not selected"),SGLocalFileVideoURL(kProfile)?SGL(@"Saved"):SGL(@"Not selected")];}
- (void)pickImage{SGLocalFilePickStaticArtwork(self,kProfile,^{[self updateStatus];});}
- (void)pickVideo{SGLocalFilePickVideo(self,kProfile,^{[self updateStatus];});}
- (void)save {
    NSDictionary *v=@{@"enabled":@(_enable.on),@"filenameTitle":@(_filename.on),@"artist":_artist.text?:@"",@"album":_album.text?:@"",@"cover":@(_cover.on),@"artwork":@(_artwork.on)};
    [NSUserDefaults.standardUserDefaults setObject:v forKey:kConfig];
}
- (void)saveAndClose{[self save];[self dismissViewControllerAnimated:YES completion:nil];}
- (void)applyExisting{
    [self save];if(!_enable.on)return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Apply to multiple tracks?") message:SGL(@"Defaults will be applied to tracks with no known customizations. Audio will be backed up first.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Apply") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){self.view.userInteractionEnabled=NO;self.navigationItem.rightBarButtonItem.enabled=NO;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{for(NSURL *file in SGLocalOwnedAudioFiles()){@autoreleasepool{SGLocalDefaultsApplyToAudio(file,NO);}}
            dispatch_async(dispatch_get_main_queue(),^{self.view.userInteractionEnabled=YES;self.navigationItem.rightBarButtonItem.enabled=YES;[self statusText];});});
    }]];SGPresentDark(a);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)statusText{[self updateStatus];}
@end
void SGLocalFileShowDefaults(UIViewController *presenter){
    if(!presenter)return;UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:[SGLocalDefaultsPage new]];nav.modalPresentationStyle=UIModalPresentationFormSheet;SGPresentDark(nav);[presenter presentViewController:nav animated:YES completion:nil];
}
