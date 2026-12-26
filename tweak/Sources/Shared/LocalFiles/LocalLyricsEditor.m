#import "Core/SGCore.h"
#import "LocalFiles.h"
#import "LocalLyrics.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
@interface SGLocalLyricsEditor : UIViewController <UIDocumentPickerDelegate>
- (instancetype)initWithURI:(NSString *)uri;
@end
@implementation SGLocalLyricsEditor {
    NSString *_uri; UITextView *_text; UISegmentedControl *_mode;
}
- (instancetype)initWithURI:(NSString *)uri { if (!(self=[super init])) return nil; _uri=[uri copy]; return self; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=SGL(@"Add or import lyrics");self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    _mode=[[UISegmentedControl alloc] initWithItems:@[SGL(@"Plain text"),@"LRC",@"HH:MM:SS"]];_mode.selectedSegmentIndex=0;
    _text=[UITextView new];_text.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];_text.backgroundColor=UIColor.secondarySystemBackgroundColor;_text.layer.cornerRadius=12;
    NSURL *existing=SGLocalLyricsLinkedURL(_uri);
    NSString *saved=existing?[NSString stringWithContentsOfURL:existing encoding:NSUTF8StringEncoding error:nil]:nil;
    if ([saved hasPrefix:@"[syna:plain]\n"]) _text.text=[saved substringFromIndex:[@"[syna:plain]\n" length]];
    else if (saved.length) { _text.text=saved; _mode.selectedSegmentIndex=1; }
    UIButton *files=[UIButton buttonWithType:UIButtonTypeSystem];[files setTitle:SGL(@"Choose from Files") forState:UIControlStateNormal];[files addTarget:self action:@selector(pick) forControlEvents:UIControlEventTouchUpInside];
    UILabel *help=[UILabel new];help.text=SGL(@"Paste lyrics, or import a TXT or LRC file. Select the timestamp format before saving.");help.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];help.numberOfLines=0;help.textColor=UIColor.secondaryLabelColor;
    UIButton *remove=[UIButton buttonWithType:UIButtonTypeSystem];
    [remove setTitle:SGL(@"Delete custom lyrics") forState:UIControlStateNormal];
    [remove setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
    [remove addTarget:self action:@selector(removeLyrics) forControlEvents:UIControlEventTouchUpInside]; remove.hidden=!existing;
    UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[_mode,help,files,_text,remove]];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=12;stack.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:stack];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],[stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],[stack.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-16]]];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)alert:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Could not import the file") message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];SGPresentDark(a);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)removeLyrics {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Delete custom lyrics") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        if (SGDeleteLinkedLyrics(self->_uri)) [self dismissViewControllerAnimated:YES completion:nil];
        else [self alert:SGL(@"Could not delete custom lyrics")];
    }]];
    SGPresentDark(a);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)save {
    if (![_text.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length && SGLocalLyricsLinkedURL(_uri)) { [self removeLyrics]; return; }
    NSError *error=nil;
    if (SGImportLocalLyricsText(_text.text,_uri,(SGLocalLyricsPasteMode)_mode.selectedSegmentIndex,&error)) [self dismissViewControllerAnimated:YES completion:nil];
    else [self alert:error.localizedDescription];
}
- (void)pick {
    UTType *lrc=[UTType typeWithFilenameExtension:@"lrc"] ?: UTTypePlainText;
    UIDocumentPickerViewController *p=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePlainText,lrc] asCopy:YES];p.delegate=self;[self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url=urls.firstObject;if (!url)return;
    BOOL scoped=[url startAccessingSecurityScopedResource];NSNumber *size=nil;[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSData *data=(size.unsignedLongLongValue>0 && size.unsignedLongLongValue<=1024*1024)?[NSData dataWithContentsOfURL:url]:nil;
    if (scoped)[url stopAccessingSecurityScopedResource];
    NSString *text=data?[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:nil;if(!text&&data)text=[[NSString alloc]initWithData:data encoding:NSUTF16StringEncoding];
    if (!text.length){[self alert:SGL(@"Could not import file. Check format, size and access.")];return;}
    _text.text=text;_mode.selectedSegmentIndex=[url.pathExtension.lowercaseString isEqualToString:@"lrc"]?1:0;
}
@end
void SGLocalFilePresentLyricsEditor(UIViewController *presenter,NSString *uri) {
    if (!presenter || !(SGLocalFileIs(uri) || [uri hasPrefix:@"spotify:track:"]))return;
    UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:[[SGLocalLyricsEditor alloc]initWithURI:uri]];
    nav.modalPresentationStyle=UIModalPresentationFormSheet;SGPresentDark(nav);[presenter presentViewController:nav animated:YES completion:nil];
}
