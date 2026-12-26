// Edit info, in the player's ⋯ menu while a local file plays, under either look: a row that opens an
// editor for the file's title, artist, album and cover, stored by the mod (LocalFiles.h).
//
// The menu is Spotify's context menu sheet, ContextMenu_InternalImpl.ContextMenuViewController, whose
// rows come from Swift item factories with no way in (Shared/Player/SpeedPitchMenu.x says more). So the
// row is the table's footer, as Speed and pitch is its header, and the sheet is the player's by
// Speed and pitch's own test. Speed and pitch takes the footer when Spotify has a header of its own in
// the table, so then the footer is left to it and Edit info is left out.
//
// The menu says nothing of the track it is for, so the row is only offered on the player's own menu,
// which is for the track playing.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <math.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "LocalFiles.h"
#import "LocalLyrics.h"
#import "SGLocalMetadata.h"

// The sheet's own measures, as Speed and pitch has them.
static const CGFloat kRowHeight = 56, kSideMargin = 16, kIconSide = 24;

static char kRowKey, kDecidedKey;

static UIFont *rowFont(void) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (UIContentSizeCategoryCompareToCategory(current, UIContentSizeCategoryExtraLarge) == NSOrderedDescending) current = UIContentSizeCategoryExtraLarge;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    return [UIFont systemFontOfSize:[UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:traits].pointSize];
}

#pragma mark - the editor

// A form sheet over the player: the three names, the cover with a menu to change it, and a row that puts
// the file's own info back. Nothing is stored until Save, so Cancel undoes everything, a cover picked
// or removed and a restore too; a swipe down with changes asks first.

typedef NS_ENUM(NSInteger, SGCoverChange) { SGCoverKept, SGCoverPicked, SGCoverRemoved };

static NSArray<NSString *> *fieldKeys(void) {
    return @[@"title", @"artist", @"album"];
}

static NSArray<NSString *> *fieldLabels(void) {
    return @[SGL(@"Title"), SGL(@"Artist"), SGL(@"Album")];
}

static NSString *trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

@interface SGLocalFileEditor : UITableViewController <UITextFieldDelegate, UIAdaptivePresentationControllerDelegate,
                                                      UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIDocumentPickerDelegate>
- (instancetype)initWithURI:(NSString *)uri;
- (instancetype)initWithURI:(NSString *)uri file:(NSURL *)url metadata:(NSDictionary *)metadata;
@end

@implementation SGLocalFileEditor {
    NSString *_uri, *_artworkDraft;
    BOOL _artworkDirty, _pickedCover, _renameChanged;
    NSInteger _ratio, _initialRatio;
    NSURL *_directFile;
    UISwitch *_renameFile;
    BOOL _writing;
    NSDictionary<NSString *, id> *_tags, *_shown;   // the file's own names, and the ones it goes by now
    NSArray<UITextField *> *_fields;
    NSArray<UILabel *> *_labels;
    NSArray<UIStackView *> *_stacks;
    NSArray<NSLayoutConstraint *> *_labelWidths;
    UITableViewCell *_coverCell, *_restoreCell;
    UIButton *_coverButton;
    UIImage *_cover;            // the cover the row shows: the stored one, or the one just picked
    SGCoverChange _coverChange;
    BOOL _hasStoredCover;
}

- (instancetype)initWithURI:(NSString *)uri { return [self initWithURI:uri file:nil metadata:nil]; }

- (instancetype)initWithURI:(NSString *)uri file:(NSURL *)url metadata:(NSDictionary *)metadata {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    _uri = [uri copy];
    _ratio = _initialRatio = MAX(0, MIN(2, SGLocalCoverChoice(uri)));
    _artworkDraft=SGLocalFileArtworkDraft(uri);
    _directFile = url;
    _tags = metadata ?: SGLocalFileTags(uri) ?: @{};
    NSMutableDictionary *shown = [_tags mutableCopy];
    NSDictionary *edit = SGLocalFileEditFor(uri);
    for (NSString *key in fieldKeys()) if ([edit[key] length]) shown[key] = edit[key];
    _shown = shown;
    NSString *path = SGLocalFileCoverPath(SGLocalFileEditFor(uri));
    _cover = path ? [UIImage imageWithContentsOfFile:path] : metadata[@"image"];
    _hasStoredCover = _cover != nil;
    if (url && path && _cover) _coverChange = SGCoverPicked; // migrate a saved R9 override into the real file
    _renameFile = [UISwitch new];
    _renameFile.on = url && SGEnabled(SGKeyLocalFileRenameDefault);
    [_renameFile addTarget:self action:@selector(renameChanged) forControlEvents:UIControlEventValueChanged];

    NSMutableArray *fields = [NSMutableArray array], *labels = [NSMutableArray array], *stacks = [NSMutableArray array], *widths = [NSMutableArray array];
    for (NSUInteger i = 0; i < fieldKeys().count; i++) {
        NSString *key = fieldKeys()[i];
        UILabel *label = [UILabel new];
        label.text = fieldLabels()[i];
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        label.adjustsFontForContentSizeCategory = YES;
        label.isAccessibilityElement = NO;   // the field reads its own label
        UITextField *field = [UITextField new];
        field.text = _shown[key];
        field.placeholder = _tags[key] ?: fieldLabels()[i];
        field.accessibilityLabel = fieldLabels()[i];
        field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        field.adjustsFontForContentSizeCategory = YES;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        field.returnKeyType = i + 1 < fieldKeys().count ? UIReturnKeyNext : UIReturnKeyDone;
        field.delegate = self;
        [field addTarget:self action:@selector(changed) forControlEvents:UIControlEventEditingChanged];
        [field setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[label, field]];
        stack.spacing = 12;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [fields addObject:field];
        [labels addObject:label];
        [stacks addObject:stack];
        [widths addObject:[label.widthAnchor constraintEqualToConstant:0]];
    }
    _fields = fields;
    _labels = labels;
    _stacks = stacks;
    _labelWidths = widths;

    self.title = SGL(@"Edit info");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _coverCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    _coverCell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIButtonConfiguration *change = [UIButtonConfiguration plainButtonConfiguration];
    change.title = SGL(@"Change");
    _coverButton = [UIButton buttonWithConfiguration:change primaryAction:nil];
    _coverButton.showsMenuAsPrimaryAction = YES;
    _coverButton.accessibilityLabel = SGL(@"Change cover");
    _coverCell.accessoryView = _coverButton;
    _restoreCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    [self fitLabels];
    [self showCover];
    [self changed];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitLabels) name:UIContentSizeCategoryDidChangeNotification object:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    NSString *draft=_artworkDraft;
    if (draft) dispatch_async(dispatch_get_main_queue(),^{SGLocalFileArtworkFinish(draft,nil,NO);});
}

// The names' labels share one width so the fields line up; at the accessibility sizes each label goes
// above its field instead.
- (void)fitLabels {
    BOOL stacked = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:self.traitCollection];
    CGFloat widest = 0;
    for (NSString *text in fieldLabels()) widest = MAX(widest, ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width));
    for (NSUInteger i = 0; i < _stacks.count; i++) {
        _stacks[i].axis = stacked ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
        _stacks[i].alignment = stacked ? UIStackViewAlignmentFill : UIStackViewAlignmentFirstBaseline;
        _labelWidths[i].constant = widest;
        _labelWidths[i].active = !stacked;
    }
}

#pragma mark - state

- (NSDictionary<NSString *, NSString *> *)names {
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < _fields.count; i++) names[fieldKeys()[i]] = _fields[i].text ?: @"";
    return names;
}

// A name the way it would be stored: an empty field is the file's own.
- (NSString *)effectiveName:(NSUInteger)i {
    NSString *typed = trimmed(_fields[i].text);
    return typed.length ? typed : _tags[fieldKeys()[i]] ?: @"";
}

- (BOOL)isDirty {
    if (_artworkDirty || _ratio != _initialRatio) return YES;
    if ((_renameFile.isOn && ![[[self effectiveName:0] stringByAppendingPathExtension:_directFile.pathExtension ?: @""] isEqual:_directFile.lastPathComponent]) || _coverChange != SGCoverKept) return YES;
    for (NSUInteger i = 0; i < _fields.count; i++) {
        if (![[self effectiveName:i] isEqualToString:_shown[fieldKeys()[i]] ?: @""]) return YES;
    }
    return NO;
}

- (BOOL)differsFromFile {
    if (_cover) return YES;
    for (NSUInteger i = 0; i < _fields.count; i++) {
        if (![[self effectiveName:i] isEqualToString:_tags[fieldKeys()[i]] ?: @""]) return YES;
    }
    return NO;
}

- (void)renameChanged { _renameChanged = YES; [self changed]; }

- (void)changed {
    BOOL dirty = self.isDirty;
    self.navigationItem.rightBarButtonItem.enabled = !_writing && (_directFile ? trimmed(_fields[0].text).length > 0 : dirty);
    // A swipe down then asks before the changes go (presentationControllerDidAttemptToDismiss:).
    self.modalInPresentation = _writing || dirty;
    BOOL restorable = self.differsFromFile;
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = _directFile ? SGL(@"Reset changes") : SGL(@"Restore file's info");
    content.textProperties.color = restorable ? UIColor.systemRedColor : UIColor.tertiaryLabelColor;
    _restoreCell.contentConfiguration = content;
    _restoreCell.userInteractionEnabled = restorable;
    _restoreCell.accessibilityTraits = UIAccessibilityTraitButton | (restorable ? 0 : UIAccessibilityTraitNotEnabled);
}

- (void)showCover {
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = SGL(@"Cover");
    content.secondaryText = SGL(!_cover ? @"The file's own" : _coverChange == SGCoverPicked ? @"New picture" : @"Your picture");
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    content.image = _cover ?: [UIImage systemImageNamed:@"music.note"];
    content.imageProperties.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleTitle2];
    content.imageProperties.tintColor = UIColor.secondaryLabelColor;
    content.imageProperties.maximumSize = CGSizeMake(56, 56);
    content.imageProperties.reservedLayoutSize = CGSizeMake(56, 56);
    content.imageProperties.cornerRadius = 8;
    content.imageProperties.accessibilityIgnoresInvertColors = YES;
    _coverCell.contentConfiguration = content;

    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray arrayWithArray:@[
        [UIAction actionWithTitle:SGL(@"Choose from Photos") image:[UIImage systemImageNamed:@"photo.on.rectangle"] identifier:nil handler:^(UIAction *action) {
            [weakSelf pickCoverFromFiles:NO];
        }],
        [UIAction actionWithTitle:SGL(@"Choose from Files") image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(UIAction *action) {
            [weakSelf pickCoverFromFiles:YES];
        }],
    ]];
    if (_cover) {
        UIAction *remove = [UIAction actionWithTitle:SGL(@"Remove cover") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
            [weakSelf useCover:nil];
        }];
        remove.attributes = UIMenuElementAttributesDestructive;
        [items addObject:remove];
    }
    _coverButton.menu = [UIMenu menuWithChildren:items];
    [_coverButton sizeToFit];
}

// nil removes the cover: the stored one goes on Save, a picked one goes at once.
- (void)useCover:(UIImage *)image {
    _cover = image;
    _pickedCover = YES;
    _coverChange = image ? SGCoverPicked : _hasStoredCover ? SGCoverRemoved : SGCoverKept;
    [self showCover];
    [self changed];
}

#pragma mark - the actions

- (void)restore {
    SGLocalFileArtworkFinish(_artworkDraft,nil,NO);
    _artworkDraft=SGLocalFileArtworkDraft(_uri); _artworkDirty=NO;
    _ratio=_initialRatio; _pickedCover=NO; _renameChanged=NO;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
    for (NSUInteger i = 0; i < _fields.count; i++) _fields[i].text = _tags[fieldKeys()[i]];
    [self.view endEditing:YES];
    if (_directFile) {
        _renameFile.on = NO; _cover = _tags[@"image"]; _coverChange = SGCoverKept;
        [self showCover]; [self changed];
    } else [self useCover:nil];
}

- (void)save {
    [self.view endEditing:YES];
    if (!_directFile) {
        if (_ratio != _initialRatio) SGLocalSetCoverChoice(_uri,_ratio);
        if (_artworkDirty) SGLocalFileArtworkFinish(_artworkDraft,_uri,YES);
        SGLocalFileSaveEdit(_uri, self.names, _coverChange == SGCoverPicked ? SGLocalFileCoverData(_cover) : nil, _coverChange != SGCoverRemoved);
        [self dismissViewControllerAnimated:YES completion:nil]; return;
    }
    if (_writing) return;
    // Ratio alone must never rewrite the embedded photo or trigger a rename.
    BOOL onlyRatio=_ratio != _initialRatio && !_artworkDirty && !_pickedCover && !_renameChanged;
    BOOL onlyArtwork=(_artworkDirty && _coverChange==SGCoverKept) || onlyRatio;
    for (NSUInteger i=0;i<_fields.count;i++) if (![[self effectiveName:i] isEqual:(_shown[fieldKeys()[i]]?:@"")]) onlyArtwork=NO;
    if (!onlyRatio && _renameFile.isOn && ![[[self effectiveName:0] stringByAppendingPathExtension:_directFile.pathExtension?:@""] isEqual:_directFile.lastPathComponent]) onlyArtwork=NO;
    if (onlyArtwork) {
        if (_ratio != _initialRatio) SGLocalSetCoverChoice(_uri,_ratio);
        if (_artworkDirty) SGLocalFileArtworkFinish(_artworkDraft,_uri,YES);
        [self dismissViewControllerAnimated:YES completion:nil];return;
    }
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:SGL(@"Write directly to audio file?")
        message:[NSString stringWithFormat:SGL(@"%@ will be backed up before writing. Spotify may treat edited tags as a new track; its playlist links may need updating."),_directFile.lastPathComponent]
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self writeMetadata]; }]];
    SGPresentDark(confirm);
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)writeMetadata {
    _writing = YES; self.modalInPresentation = YES; self.tableView.userInteractionEnabled = NO;
    self.navigationItem.leftBarButtonItem.enabled = NO; [self changed];
    NSURL *file = _directFile;
    NSDictionary *names = self.names;
    UIImage *cover = _cover;
    SGCoverChange change = _coverChange;
    BOOL renameFile = _renameFile.isOn;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSError *error = nil;
        NSURL *result = SGLocalWriteMetadata(file,names,cover,change,renameFile,&error);
        NSString *newURI=result?SGLocalUniqueURIForFile(result,SGLocalReadMetadata(result)):nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_writing=NO; self.tableView.userInteractionEnabled=YES; self.navigationItem.leftBarButtonItem.enabled=YES;
            [self changed];
            if (result && newURI) {
                NSString *root=self->_uri?:newURI;
                if (SGLocalFileBindIdentity(root,newURI)) SGLocalFileSaveEdit(root,names,change==SGCoverPicked?SGLocalFileCoverData(cover):nil,change!=SGCoverRemoved);
            } else if (result && SGLocalFileIs(self->_uri)) {
                SGLocalFileSaveEdit(self->_uri,names,change==SGCoverPicked?SGLocalFileCoverData(cover):nil,change!=SGCoverRemoved);
            }
            if (result && self->_ratio != self->_initialRatio) SGLocalSetCoverChoice(self->_uri?:newURI,self->_ratio);
            if (result && self->_artworkDirty) SGLocalFileArtworkFinish(self->_artworkDraft,self->_uri?:newURI,YES);
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(result ? @"Audio file updated" : @"Could not edit audio file")
                message:result ? SGL(@"The tags have been written and verified. Close and reopen Spotify so it scans the file again. The original backup is kept on this device.") : (error.localizedDescription ?: SGL(@"The original was not changed."))
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                if (result) [self dismissViewControllerAnimated:YES completion:nil];
            }]];
            SGPresentDark(alert);
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)cancel {
    if (self.isDirty) [self confirmDiscard];
    else [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)confirmDiscard {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Discard changes") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Keep editing") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    SGPresentDark(sheet);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentationControllerDidAttemptToDismiss:(UIPresentationController *)presentationController {
    [self confirmDiscard];
}

- (void)pickCoverFromFiles:(BOOL)files {
    [self.view endEditing:YES];
    UIViewController *picker;
    if (files) {
        // A copy, so it is the app's own to read.
        UIDocumentPickerViewController *documents = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
        documents.delegate = self;
        picker = documents;
    } else {
        // Runs out of the app's process, so no Photos permission is asked.
        UIImagePickerController *photos = [UIImagePickerController new];
        photos.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        photos.delegate = self;
        picker = photos;
    }
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    if (image) [self useCover:image];
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSData *data = urls.firstObject ? [NSData dataWithContentsOfURL:urls.firstObject] : nil;
    UIImage *image = data ? [UIImage imageWithData:data] : nil;
    if (image) {
        [self useCover:image];
        return;
    }
    SGLog(@"local files: selected file is not an image");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Not an image") message:SGL(@"Pick a JPEG, PNG or HEIC file.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSUInteger i = [_fields indexOfObject:field];
    if (i != NSNotFound && i + 1 < _fields.count) [_fields[i + 1] becomeFirstResponder];
    else [field resignFirstResponder];
    return NO;
}

#pragma mark - the table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _directFile ? 4 : 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section==1 && SGLocalFileIs(_uri)) return 4;
    return section == 0 ? (NSInteger)_fields.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0 && [_tags[@"displayOnly"] boolValue]) return SGL(@"Audio detected. Only Synatify can display these edits. The original audio and its name are preserved.");
    if (section == 0) return _directFile ? [NSString stringWithFormat:SGL(@"File: %@"),_directFile.lastPathComponent] : SGL(@"Kept by Vitrine for this file. The file itself is not changed.");
    if (section == 3) return SGL(@"Optional. Renaming may change the way Spotify identifies this track.");
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) {
        if (indexPath.row==0) return _coverCell;
        if (indexPath.row==3) {
            UITableViewCell *option = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            option.textLabel.text = SGL(@"Cover ratio");
            UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
            NSArray *labels = @[SGL(@"Use default"), SGL(@"Square"), SGL(@"Full image")];
            NSMutableArray *items = [NSMutableArray array];
            __weak typeof(self) owner = self;
            NSInteger selected = _ratio;
            __weak UITableView *weakTable = tableView;
            [labels enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
                UIAction *a = [UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *action) {
                    typeof(self) strong = owner;
                    if (!strong) return;
                    strong->_ratio = (NSInteger)i;
                    [strong changed];
                    [weakTable reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
                }];
                if ((NSInteger)i == selected) a.state = UIMenuElementStateOn;
                [items addObject:a];
            }];
            button.menu = [UIMenu menuWithTitle:@"" children:items];
            button.showsMenuAsPrimaryAction = YES;
            [button setTitle:labels[selected] forState:UIControlStateNormal];
            [button sizeToFit];
            option.accessoryView = button;
            option.selectionStyle = UITableViewCellSelectionStyleNone;
            return option;
        }
        UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text=SGL(indexPath.row==1?@"Personal artwork":@"Add or import lyrics");
        cell.detailTextLabel.text=indexPath.row==1?(SGLocalFileVideoURL(_artworkDraft)?SGL(@"Video artwork"):SGLocalFileStaticArtworkURL(_artworkDraft)?SGL(@"Photo artwork"):nil):SGImportedLRCLinkedTo(_uri);
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator; return cell;
    }
    if (indexPath.section == 2) return _restoreCell;
    if (indexPath.section == 3) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        UIListContentConfiguration *c = [UIListContentConfiguration cellConfiguration];
        c.text = SGL(@"Rename file to song title"); cell.contentConfiguration=c;
        cell.accessoryView=_renameFile; cell.selectionStyle=UITableViewCellSelectionStyleNone; return cell;
    }
    // One cell per name, made once: the field keeps what was typed while the table scrolls.
    UIStackView *stack = _stacks[(NSUInteger)indexPath.row];
    if (stack.superview) return (UITableViewCell *)stack.superview.superview;
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [cell.contentView addSubview:stack];
    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:margins.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
    ]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) [_fields[(NSUInteger)indexPath.row] becomeFirstResponder];
    if (indexPath.section == 1 && indexPath.row==1) {
        __weak typeof(self) weakSelf=self;
        SGLocalFilePickArtwork(self,_artworkDraft,^{
            typeof(self) strongSelf=weakSelf;
            if(!strongSelf)return;
            strongSelf->_artworkDirty=YES;
            [strongSelf changed];
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
        });
    }
    if (indexPath.section == 1 && indexPath.row==2) SGLocalFilePresentLyricsEditor(self,_uri);
    if (indexPath.section == 2) [self restore];
}

@end

static UIViewController *topOf(UIViewController *presenter) {
    UIViewController *top = presenter;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    return top;
}

static void openEditor(UIViewController *presenter, NSString *uri, NSURL *url, NSDictionary *metadata) {
    if ([metadata[@"displayOnly"] boolValue]) {
        if (!SGLocalFileIs(uri)) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:SGL(@"Could not edit audio file")
                message:SGL(@"Audio detected, but the track is ambiguous. Open it from the player to avoid editing a different file.")
                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
            SGPresentDark(a);
            [topOf(presenter) presentViewController:a animated:YES completion:nil];
            return;
        }
        url = nil;
    }
    SGLocalFileEditor *editor = [[SGLocalFileEditor alloc] initWithURI:uri file:url metadata:metadata];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:editor];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    SGPresentDark(navigation); navigation.presentationController.delegate = editor;
    UISheetPresentationController *sheet = navigation.sheetPresentationController;
    sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    sheet.prefersGrabberVisible = YES;
    [topOf(presenter) presentViewController:navigation animated:YES completion:nil];
}
static BOOL matchesFile(NSString *uri, NSURL *file, NSDictionary *tags) {
    NSDictionary *old=SGLocalFileTags(uri);
    NSString *oldTitle=old[@"title"], *stem=file.lastPathComponent.stringByDeletingPathExtension;
    return tags && oldTitle.length && ([oldTitle isEqualToString:tags[@"title"]] || [oldTitle isEqualToString:stem]) &&
        fabs([old[@"seconds"] doubleValue]-[tags[@"seconds"] doubleValue]) <= 1.5 &&
        (![old[@"artist"] length] || [old[@"artist"] isEqualToString:tags[@"artist"]]) &&
        (![old[@"album"] length] || [old[@"album"] isEqualToString:tags[@"album"]]);
}

@interface SGLocalAudioManager : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) NSString *uri;
@end
@implementation SGLocalAudioManager {
    NSArray<NSURL *> *_files, *_allFiles;
    NSDictionary<NSURL *, NSDictionary *> *_metadata;
    NSUInteger _scan;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller {
    NSString *query=trimmed(controller.searchBar.text);
    if (!query.length) _files=_allFiles;
    else {
        NSMutableArray *matches=[NSMutableArray array];
        for (NSURL *file in _allFiles) {
            NSDictionary *tags=_metadata[file];
            NSArray *values=@[file.lastPathComponent, tags[@"title"] ?: @"", tags[@"artist"] ?: @"", tags[@"album"] ?: @""];
            for (NSString *value in values) {
                if ([value rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location != NSNotFound) {
                    [matches addObject:file]; break;
                }
            }
        }
        _files=matches;
    }
    [self.tableView reloadData];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=SGL(@"Manage local music");
    UISearchController *search=[[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation=NO;
    search.searchResultsUpdater=self;
    search.searchBar.placeholder=SGL(@"Search local music");
    self.navigationItem.searchController=search;
    self.navigationItem.hidesSearchBarWhenScrolling=NO;
    self.definesPresentationContext=YES;
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSUInteger scan=++_scan;
    _allFiles=SGLocalOwnedAudioFiles();
    _metadata=@{};
    [self updateSearchResultsForSearchController:self.navigationItem.searchController];
    NSArray<NSURL *> *files=_allFiles;
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSMutableDictionary *metadata=[NSMutableDictionary dictionary];
        for (NSURL *file in files) {
            @autoreleasepool {
                NSMutableDictionary *tags=[SGLocalReadMetadata(file) mutableCopy];
                [tags removeObjectForKey:@"image"];
                if (tags) metadata[file]=tags;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            SGLocalAudioManager *owner=weakSelf;
            if (!owner || owner->_scan!=scan) return;
            owner->_metadata=metadata;
            [owner updateSearchResultsForSearchController:owner.navigationItem.searchController];
        });
    });
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)_files.count; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return _files.count ? SGL(@"Select the actual file to edit. Your original audio is backed up before changes.") : SGL(@"No supported audio files found in Spotify's folder.");
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text=_files[path.row].lastPathComponent; cell.textLabel.numberOfLines=2;
    NSDictionary *tags=_metadata[_files[path.row]];
    NSString *artist=tags[@"artist"];
    cell.detailTextLabel.text=artist.length ? [NSString stringWithFormat:@"%@ · %@",artist,_files[path.row].pathExtension.uppercaseString] : _files[path.row].pathExtension.uppercaseString;
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    NSURL *file=_files[path.row]; NSString *uri=self.uri;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSDictionary *tags=SGLocalReadMetadata(file);
        NSString *candidate=SGLocalUniqueURIForFile(file,tags);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.view.window) return;
            if (!tags) {
                UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Could not edit audio file") message:SGL(@"No readable audio track. Check the format, file access and the 500 MB limit.") preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]]; SGPresentDark(a);
                [self presentViewController:a animated:YES completion:nil]; return;
            }
            BOOL same=matchesFile(uri,file,tags);
            // User explicitly selected a real file. Only attach the previous URI's override when it matches.
            NSString *identity=candidate?(same?uri:candidate):nil;
            if (identity && !SGLocalFileBindIdentity(identity,candidate)) identity=nil;
            openEditor(self,identity,file,tags);
        });
    });
}
@end
static void openManager(UIViewController *presenter,NSString *uri) {
    SGLocalAudioManager *manager=[[SGLocalAudioManager alloc] initWithStyle:UITableViewStyleInsetGrouped]; manager.uri=uri;
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:manager];
    nav.modalPresentationStyle=UIModalPresentationFormSheet; SGPresentDark(nav);
    [topOf(presenter) presentViewController:nav animated:YES completion:nil];
}
void SGLocalFileManage(UIViewController *presenter) { if (presenter) openManager(presenter,nil); }
void SGLocalFilePresentEditor(UIViewController *presenter, NSString *uri) {
    if (!presenter || !SGLocalFileIs(uri)) return;
    NSArray *files=SGLocalOwnedAudioFiles();
    if (!files.count) { openEditor(presenter,uri,nil,nil); return; }
    if (!SGEnabled(SGKeyLocalFileDirectEditor)) { openManager(presenter,uri); return; }
    __weak UIViewController *weakPresenter=presenter;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSURL *match=nil;
        NSDictionary *metadata=nil;
        BOOL ambiguous=NO;
        for (NSURL *file in files) {
            @autoreleasepool {
                NSDictionary *tags=SGLocalReadMetadata(file);
                if (!matchesFile(uri,file,tags)) continue;
                if (match) { ambiguous=YES; break; }
                match=file; metadata=tags;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *host=weakPresenter;
            if (!host || !host.viewIfLoaded.window) return;
            if (match && !ambiguous && SGLocalFileBindIdentity(uri,SGLocalFileCanonicalURI(metadata))) openEditor(host,uri,match,metadata);
            else openManager(host,uri);
        });
    });
}

#pragma mark - the row

@interface SGEditInfoRow : UIControl
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, weak) UIViewController *menu;
@end

@implementation SGEditInfoRow {
    UIImageView *_icon;
    UILabel *_title;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIColor *secondary = [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
    UIImage *glyph = [UIImage systemImageNamed:@"pencil" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]];
    // Colors drawn in, so nothing passes through the sheet's tint.
    _icon = [[UIImageView alloc] initWithImage:[glyph imageWithTintColor:secondary renderingMode:UIImageRenderingModeAlwaysOriginal]];
    _icon.contentMode = UIViewContentModeCenter;
    _title = [UILabel new];
    _title.font = rowFont();
    _title.textColor = UIColor.whiteColor;
    _title.text = SGL(@"Edit info");
    for (UIView *view in @[_icon, _title]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = SGL(@"Edit info");
    [self addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    [self addTarget:self action:@selector(highlight) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(unhighlight) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _icon.frame = CGRectMake(rtl ? width - kSideMargin - kIconSide : kSideMargin, (kRowHeight - kIconSide) / 2, kIconSide, kIconSide);
    CGFloat titleX = kSideMargin + kIconSide + kSideMargin;
    _title.frame = CGRectMake(rtl ? kSideMargin : titleX, 0, MAX(0, width - titleX - kSideMargin), kRowHeight);
}

- (void)highlight {
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

- (void)unhighlight {
    [UIView animateWithDuration:0.2 animations:^{ self.backgroundColor = UIColor.clearColor; }];
}

// One sheet at a time: Spotify's menu goes before the editor comes up over what presented it.
- (void)open {
    UIViewController *menu = self.menu, *host = menu.presentingViewController;
    NSString *uri = self.uri;
    if (!host) {
        SGLocalFilePresentEditor(menu, uri);
        return;
    }
    [menu dismissViewControllerAnimated:YES completion:^{ SGLocalFilePresentEditor(host, uri); }];
}

@end

#pragma mark - the menu

static UITableView *findTable(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = findTable(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static BOOL freeSlot(UIView *view) {
    return !view || view.bounds.size.height < 1;
}

static void decide(UIViewController *menu, BOOL offered) {
    objc_setAssociatedObject(menu, &kDecidedKey, @(offered), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void install(UIViewController *menu) {
    UIView *root = menu.viewIfLoaded;
    if (!root || [objc_getAssociatedObject(menu, &kDecidedKey) isEqual:@NO]) return;
    UITableView *table = findTable(root, 0);
    CGFloat width = table.bounds.size.width;
    if (width <= 0) return;
    SGEditInfoRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (!row) {
        NSString *uri = SGURIString(SGPlayerState().track.URI);
        if (!SGLocalFileIs(uri) || !SGPlayerMenuIsPlayers(menu)) {
            decide(menu, NO);
            return;
        }
        UIView *header = table.tableHeaderView;
        BOOL headerOurs = freeSlot(header) || SGClassStartsWith(header.class, @"SG");
        if (!headerOurs || !freeSlot(table.tableFooterView)) {
            SGLog(@"local files: the menu's table has %@ and %@, Edit info left out",
                  header ? NSStringFromClass(header.class) : @"no header", table.tableFooterView ? NSStringFromClass(table.tableFooterView.class) : @"no footer");
            decide(menu, NO);
            return;
        }
        decide(menu, YES);
        row = [[SGEditInfoRow alloc] initWithFrame:CGRectMake(0, 0, width, kRowHeight)];
        row.uri = uri;
        row.menu = menu;
        objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
        SGLog(@"local files: Edit info offered");
        return;
    }
    // Spotify replaced the footer, or the table changed width: put it back at the table's width.
    if (table.tableFooterView != row || fabs(row.frame.size.width - width) > 0.5) {
        row.frame = CGRectMake(0, row.frame.origin.y, width, kRowHeight);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
    }
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    install((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
