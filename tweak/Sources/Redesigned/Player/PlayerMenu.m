// Player redesign: the ⋯ opens the system menu (Redesigned/ContextMenu): Share, Add to playlist and Add to
// queue in a row at its top, then the player's own items here, then More with the rest of Spotify's rows. The
// player's items take over what Speed and pitch's block is on Spotify's sheet:
//
//     Speed, Pitch & Reverb   opens the sliders in a popover from the ⋯ (SGPlayerShowSpeedPitchPanel): speed,
//                             pitch, reverb and Pitch follows speed, as on Spotify's sheet (issue #14)
//     Lyrics Source           a song's lyrics from another source than the one the order chose (issue #67), in a
//                             popover from the ⋯ that asks every source and lists each as it answers
//     Lyrics timing           this song's lyrics earlier or later than the Lyrics page's Delay has them, in steps
//                             of 0.1 and 0.5 s that leave the menu open, shown only for a song with timed lyrics
//     Download                Pixie's download of the song playing (Shared/Pixie), only while Pixie is loaded
//
// The item says under its name what is not as Spotify plays it, so the menu reads as a settings summary.
#import "Core/SGCore.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/ContextMenu/SGRDropdownController.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SleepTimer.h"
#import "SGRShareLyrics.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsLibrary/SGLyricsLibrary.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/Pixie/PixieDownloads.h"
#import "Settings/SGPageStyle.h"
#import "Player.h"
#import "Shared/MusicTools/SGMusicTools.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Settings/SGModPage.h"

static __weak UIView *sg_moreButton;   // the ⋯ the panels come from

static UIImage *symbol(NSString *name) {
    return [UIImage systemImageNamed:name];
}

static NSString *speedText(double speed) {
    NSString *text = [NSString stringWithFormat:@"%.2f", speed];
    while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return [text stringByAppendingString:@"×"];
}

static NSString *semitonesText(float semitones) {
    if (semitones == 0) return SGL(@"Original");
    return [NSString stringWithFormat:@"%@%.0f %@", semitones > 0 ? @"+" : @"−", fabsf(semitones), fabsf(semitones) == 1 ? SGL(@"Semitone") : SGL(@"Semitones")];
}

// While pitch follows a speed that is not normal, the speed sets the pitch and the semitones are not played
// (SGTimePitch.h), so they stand aside, as on the sheet.
static BOOL pitchFollowing(void) {
    return SGPlayerSpeedAllowed() && SGPlayerPitchFollowsSpeed() && SGPlayerSpeed() != 1;
}

// One item for the three, which says what is not as Spotify plays it, or Normal.
static UIAction *soundMenu(void) {
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    if (SGPlayerSpeedAllowed() && fabs(SGPlayerSpeed() - 1) >= 0.01) [changed addObject:speedText(SGPlayerSpeed())];
    if (SGPlayerPitchAvailable() && !pitchFollowing() && SGPlayerPitch() != 0) [changed addObject:semitonesText(SGPlayerPitch())];
    if (SGPlayerReverb() > 0) [changed addObject:[NSString stringWithFormat:SGL(@"Reverb %.0f%%"), SGPlayerReverb()]];
    UIAction *open = [UIAction actionWithTitle:SGL(@"Speed, Pitch & Reverb") image:symbol(@"slider.horizontal.3") identifier:SGRDropdownSpeedAction
                                       handler:^(UIAction *action) {
        if (SGBelowiOS26()) {
            UIViewController *panel = SGPlayerSpeedPitchPanelController();
            if (SGRDropdownPresentContent(sg_moreButton, panel, panel.preferredContentSize)) return;
        }
        SGPlayerShowSpeedPitchPanel(sg_moreButton);
    }];
    open.subtitle = changed.count ? [changed componentsJoinedByString:@", "] : SGL(@"Normal");
    return open;
}

static NSString *sheetKind(void);

static NSString *timingText(NSArray<SGKaraokeLine *> *lines) {
    switch (SGKaraokeLinesTiming(lines)) {
        case SGKaraokeTimingWords: return SGL(@"Word by word");
        case SGKaraokeTimingLine: return SGL(@"Line by line");
        default: return SGL(@"Not synced");
    }
}

// A row of the panel: a source to pick (nil key: Automatic), or one still asked, or the note that none has lines,
// and last the row that fetches the track's lyrics again.
@interface SGRSourceRow : NSObject
@property (nonatomic, copy) NSString *key, *title, *subtitle;
@property (nonatomic) BOOL picked, asking, note, again;
@end

@implementation SGRSourceRow
@end

static NSArray<SGRSourceRow *> *sourceRows(NSString *track) {
    NSArray<NSString *> *asking = nil;
    NSDictionary<NSString *, SGLyricsResult *> *offers = SGLyricsOffersSoFar(track, &asking);
    NSString *current = SGLyricsChosenSource(track);
    SGRSourceRow *automatic = [SGRSourceRow new];
    automatic.title = SGL(@"Automatic");
    automatic.subtitle = current ? SGL(@"As the order chooses") : SGLyricsCreditFor(track);
    automatic.picked = !current;
    NSMutableArray<SGRSourceRow *> *rows = [NSMutableArray arrayWithObject:automatic];
    for (NSString *key in SGLyricsOrder()) {
        SGLyricsResult *offer = offers[key];
        BOOL out = [asking containsObject:key];
        if (!offer && !out) continue;
        SGRSourceRow *row = [SGRSourceRow new];
        row.key = key;
        row.title = SGLyricsProviderFor(key).name;
        row.subtitle = offer ? timingText(offer.karaokeLines) : @"Asking…";
        row.asking = !offer;
        row.picked = offer && [key isEqualToString:current];
        [rows addObject:row];
    }
    for (NSDictionary *item in SGPersonalVersions(track)) {
        SGRSourceRow *row = [SGRSourceRow new];
        row.key = item[@"key"];
        row.title = item[@"name"];
        row.subtitle = [item[@"ext"] uppercaseString];
        row.picked = [row.key isEqual:current];
        [rows addObject:row];
    }
    if (rows.count == 1 && !SGLyricsOff(track)) {
        SGRSourceRow *none = [SGRSourceRow new];
        none.title = SGL(SGLyricsRequestFailed(track) ? @"Lyrics unavailable. Try again later." : @"No Source Has Lyrics");
        none.note = YES;
        [rows addObject:none];
    }
    SGRSourceRow *again = [SGRSourceRow new];
    again.title = SGL(@"Fetch Lyrics Again");
    again.subtitle = SGL(@"Forgets the saved lyrics and asks every source");
    again.again = YES;
    if (!SGLyricsOff(track)) [rows addObject:again];
    SGRSourceRow *off = [SGRSourceRow new];
    off.key = SGLyricsOffKey;
    off.title = SGL(@"No lyrics");
    off.picked = [current isEqual:off.key];
    [rows addObject:off];
    SGRSourceRow *add = [SGRSourceRow new];
    add.title = SGL(@"+ Add lyrics");
    add.key = @"syna.add";
    [rows addObject:add];
    return rows;
}

static UIMenuElementAttributes keepOpen(void) {
    return SGFlag(SGRKeyKeepMenu, YES) ? UIMenuElementAttributesKeepsMenuPresented : 0;
}

static void chooseRow(NSString *track, SGRSourceRow *row) {
    if (![track isEqual:SGKaraokePlayingTrack()]) return;
    if ([row.key isEqual:@"syna.add"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGPersonalOpen(track, YES); });
    } else if (SGMode(row.key) == SGSourcePersonal || SGMode(row.key) == SGSourceDisabled) SGChoosePersonal(track, row.key);
    else if (row.again) SGLyricsFetchAgain(track);
    else if (row.key) SGLyricsChooseSource(track, row.key);
    else SGLyricsChooseAutomatic(track);
}

static UIMenu *ownedLyricsSourceRows(NSString *track) {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (SGRSourceRow *row in sourceRows(track)) {
        UIAction *action = [UIAction actionWithTitle:row.title image:nil identifier:[@"synatify.source." stringByAppendingString:row.key ?: row.title] handler:^(__unused UIAction *selected) {
            chooseRow(track, row);
        }];
        action.subtitle = SGL(row.subtitle);
        action.attributes = (row.asking || row.note) ? UIMenuElementAttributesDisabled : 0;
        if (![row.key isEqual:@"syna.add"]) action.attributes |= keepOpen();
        action.state = row.picked ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    return [UIMenu menuWithTitle:SGL(@"Lyrics Source") children:actions];
}

// The Lyrics Source panel, a popover from the ⋯ like Speed, Pitch & Reverb's: a menu's submenu ran its rows
// under its own title when scrolled, and could not take a source that answered after it opened. Here the title
// scrolls with the rows, and each answer fills its row in while the panel is open.
@interface SGRLyricsSourcePanel : UITableViewController
@property (nonatomic, copy) NSString *track;
@end

@implementation SGRLyricsSourcePanel {
    NSArray<SGRSourceRow *> *_rows;
}

static const CGFloat kSourcePanelWidth = 300, kSourcePanelMaxHeight = 440;

- (instancetype)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = UIColor.clearColor;
    UILabel *title = [UILabel new];
    title.text = SGL(@"Lyrics Source");
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    title.textColor = UIColor.labelColor;
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    title.frame = CGRectMake(20, 16, kSourcePanelWidth - 40, ceil(title.font.lineHeight));
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kSourcePanelWidth, CGRectGetMaxY(title.frame) + 6)];
    [header addSubview:title];
    self.tableView.tableHeaderView = header;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(offersChanged:) name:SGLyricsOffersDidChangeNotification object:nil];
    SGLyricsAskOffers(_track);
    [self rebuild];
}

// Below iOS 26 the popover's blur gives way to the ⋯ menu's glass, as Speed, Pitch & Reverb's does (PlayerPanelGlass.m).
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGPlayerStylePanel(self.view);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGPlayerStylePanel(self.view);
}

- (void)offersChanged:(NSNotification *)note {
    if ([note.object isEqual:_track]) [self rebuild];
}

// Automatic, checked while nothing is picked and naming what the order chose, then the sources in the order:
// those with lines for the track, the one picked checked, and those still asked with a spinner.
- (void)rebuild {
    _rows = sourceRows(_track);
    [self.tableView reloadData];
    [self.tableView layoutIfNeeded];
    // Every responding provider can add or remove a row. The hosted Legacy
    // dropdown follows this intrinsic table height, rather than fixing it to
    // the first response or truncating it at an arbitrary 440pt. iOS 26's popover keeps its 440pt limit.
    CGFloat height = MAX(1, self.tableView.contentSize.height);
    if (!SGBelowiOS26()) height = MIN(height, kSourcePanelMaxHeight);
    self.preferredContentSize = CGSizeMake(kSourcePanelWidth, height);
    if (SGBelowiOS26()) SGRDropdownRefreshContentSize(self);
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SGRSourceRow *row = _rows[path.row];
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"source"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"source"];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = SGL(row.title);
    content.secondaryText = SGL(row.subtitle);
    BOOL dim = row.asking || row.note;
    content.textProperties.color = dim ? UIColor.secondaryLabelColor : UIColor.labelColor;
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    cell.tintColor = UIColor.labelColor;
    cell.selectionStyle = dim ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    cell.accessoryType = row.picked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    UIActivityIndicatorView *spinner = nil;
    if (row.asking) {
        spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
    }
    cell.accessoryView = spinner;
    cell.accessibilityTraits = dim ? UIAccessibilityTraitNotEnabled : UIAccessibilityTraitButton | (row.picked ? UIAccessibilityTraitSelected : 0);
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)path {
    SGRSourceRow *row = _rows[path.row];
    return row.asking || row.note ? nil : path;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    SGRSourceRow *row = _rows[path.row];
    NSString *track = _track;
    if (keepOpen() && ![row.key isEqual:@"syna.add"] && [track isEqual:SGKaraokePlayingTrack()]) {
        chooseRow(track, row);
        [self rebuild];
        return;
    }
    if (self.presentingViewController) {
        [self dismissViewControllerAnimated:YES completion:^{ chooseRow(track,row); }];
    } else {
        SGRDropdownDismissHosted(self);
        chooseRow(track,row);
    }
}
@end

// `anchor` is the button the menu opened from (the ⋯, or the lyrics button held), which the panel comes from.
static UIAction *lyricsSourceItem(UIView *anchor) {
    NSString *track = SGKaraokePlayingTrack();
    if (!track.length || [sheetKind() isEqualToString:@"episode"]) return nil;
    __weak UIView *from = anchor;
    UIAction *open = [UIAction actionWithTitle:SGL(@"Lyrics Source") image:symbol(@"quote.bubble") identifier:SGRDropdownLyricsAction handler:^(UIAction *action) {
        if (SGBelowiOS26() && SGUseLegacyGlass()) {
            SGLyricsAskOffers(track);
            if (SGRDropdownPresentLiveRows(from, ^UIMenu *{ return ownedLyricsSourceRows(track); },
                                          SGLyricsOffersDidChangeNotification, track)) return;
        }
        SGRLyricsSourcePanel *panel = [SGRLyricsSourcePanel new];
        panel.track = track;
        panel.preferredContentSize = CGSizeMake(kSourcePanelWidth, 200);
        if (SGBelowiOS26() && SGRDropdownPresentAdaptiveContent(from, panel, panel.preferredContentSize)) return;
        SGPresentPopover(panel, from);
    }];
    open.subtitle = SGLyricsCreditFor(track);
    return open;
}

static NSString *offsetText(NSInteger ms) {
    return ms ? [NSString stringWithFormat:@"%+.1f s", ms / 1000.0] : SGL(@"No offset");
}

static UIMenuIdentifier const kTimingMenu = @"spotifyglass.lyricsTiming";

// `hold` is the lyrics button's hold the menu opened from, nil for the ⋯'s.
static UIMenu *lyricsTimingItem(UIContextMenuInteraction *hold) {
    NSString *track = SGKaraokePlayingTrack();
    if (!track.length || [sheetKind() isEqualToString:@"episode"]) return nil;
    if (SGKaraokeLinesTiming(SGPresentationLyrics(track)) == SGKaraokeTimingNone) return nil;
    BOOL held = hold != nil;
    __weak UIContextMenuInteraction *weakHold = hold;
    // The menu is the song's it opened on: a change after the song has changed moves nothing. The menu stays up
    // after one, so what it says of the offset is put right in the menu it opened from.
    void (^change)(NSInteger) = ^(NSInteger ms) {
        if (![track isEqualToString:SGKaraokePlayingTrack()]) return;
        SGLyricsSetTrackOffsetMs(track, ms);
        UIContextMenuInteraction *shown = held ? weakHold : SGRSystemMenuFront(sg_moreButton).contextMenuInteraction;
        [shown updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
            return [visible.identifier isEqualToString:kTimingMenu] ? lyricsTimingItem(weakHold) ?: visible : visible;
        }];
    };
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (NSNumber *step in @[@-100, @100, @-500, @500]) {
        NSInteger ms = step.integerValue;
        NSString *title = [NSString stringWithFormat:@"%@ %.1f s", ms < 0 ? SGL(@"Earlier") : SGL(@"Later"), labs(ms) / 1000.0];
        UIAction *action = [UIAction actionWithTitle:title image:symbol(ms < 0 ? @"backward" : @"forward") identifier:[NSString stringWithFormat:@"synatify.offset.%ld", (long)ms]
                                             handler:^(__unused UIAction *selected) { change(SGLyricsTrackOffsetMs(track) + ms); }];
        action.attributes = keepOpen();
        [actions addObject:action];
    }
    UIAction *reset = [UIAction actionWithTitle:SGL(@"Reset") image:symbol(@"arrow.counterclockwise") identifier:@"synatify.offset.reset"
                                        handler:^(__unused UIAction *selected) { change(0); }];
    reset.attributes = keepOpen() | (SGLyricsTrackOffsetMs(track) ? 0 : UIMenuElementAttributesDisabled);
    [actions addObject:reset];
    UIMenu *menu = [UIMenu menuWithTitle:SGL(@"Lyrics timing") image:symbol(@"timer") identifier:kTimingMenu options:0 children:actions];
    menu.subtitle = offsetText(SGLyricsTrackOffsetMs(track));
    return menu;
}

// Pixie's download of the song playing, when Pixie is in the IPA. Its result comes up in Pixie's banner.
// It fills in once Pixie has looked up the song: a song already downloaded or downloading says so and is dimmed.
static UIMenuElement *downloadItem(void) {
    SPTPlayerTrack *track = SGPlayerState().track;
    NSString *uri = SGURIString(track.URI), *title = track.trackTitle;
    if (!SGPixieCanDownloadTrack(uri)) return nil;
    return [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SGPixieReadTrackState(uri, 1, ^(SGPixieTrackState state) {
            if (state == SGPixieTrackDownloaded || state == SGPixieTrackDownloading) {
                BOOL done = state == SGPixieTrackDownloaded;
                UIAction *shown = [UIAction actionWithTitle:done ? SGL(@"Downloaded") : SGL(@"Downloading…")
                                                      image:symbol(done ? @"arrow.down.circle.fill" : @"arrow.down.circle.dotted")
                                                 identifier:nil handler:^(__unused UIAction *action) {}];
                shown.attributes = UIMenuElementAttributesDisabled;
                completion(@[shown]);
                return;
            }
            completion(@[[UIAction actionWithTitle:SGL(@"Download") image:symbol(@"arrow.down.circle") identifier:nil
                                           handler:^(__unused UIAction *action) { SGPixieDownloadTrack(uri, title); }]]);
        });
    }];
}

static UIAction *shareLyricsItem(void) {
    NSString *track = SGURIString(SGPlayerState().track.URI);
    if ((!SGLocalFileIs(track) && ![track hasPrefix:@"spotify:track:"]) ||
        !SGPresentationLyrics(SGKaraokePlayingTrack()).count) return nil;
    return [UIAction actionWithTitle:SGL(@"Share lyrics") image:symbol(@"text.quote") identifier:nil
        handler:^(__unused UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ SGRShareLyrics(track); });
        }];
}

static BOOL canSetSynaTimer(void) {
    if (!SGPlayerState().sleepTimer.type) return YES;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Spotify sleep timer is running")
        message:SGL(@"Cancel the current Spotify timer in the controls below before setting a new one.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert); [SGTopController() presentViewController:alert animated:YES completion:nil];
    return NO;
}
static UIMenu *customSleepTimerMenu(void) {
    UIAction *enter = [UIAction actionWithTitle:SGL(@"Enter custom minutes") image:symbol(@"keyboard") identifier:nil
        handler:^(__unused UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!canSetSynaTimer()) return;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Sleep timer")
                    message:SGL(@"Enter minutes before music pauses.") preferredStyle:UIAlertControllerStyleAlert];
                [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
                    field.keyboardType = UIKeyboardTypeNumberPad;
                    field.placeholder = SGL(@"Minutes");
                }];
                UITextField *field = alert.textFields.firstObject;
                [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
                [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *ok) {
                    NSString *value = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    NSScanner *scanner = [NSScanner scannerWithString:value ?: @""];
                    long long minutes = 0;
                    if (![scanner scanLongLong:&minutes] || !scanner.isAtEnd || minutes < 1 || minutes > 1440) {
                        UIAlertController *invalid = [UIAlertController alertControllerWithTitle:SGL(@"Invalid minutes")
                            message:SGL(@"Enter a positive whole number.") preferredStyle:UIAlertControllerStyleAlert];
                        [invalid addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            SGPresentDark(invalid);
                            [SGTopController() presentViewController:invalid animated:YES completion:nil];
                        });
                        return;
                    }
                    if (!SGPlayerState().sleepTimer.type) SGSetSleepTimer(SGSleepTimerAtTime, minutes * 60.0);
                }]];
                SGPresentDark(alert);
                [SGTopController() presentViewController:alert animated:YES completion:nil];
            });
        }];
    NSDate *end = SGSleepTimerEnd();
    NSMutableArray *actions = [NSMutableArray array];
    for (NSNumber *minutes in @[@1,@5,@10,@15,@30,@45,@60]) {
        NSString *title = minutes.integerValue == 60 ? SGL(@"1 hour") : [NSString stringWithFormat:SGL(@"%@ minutes"), minutes];
        [actions addObject:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(__unused UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (canSetSynaTimer()) SGSetSleepTimer(SGSleepTimerAtTime, minutes.doubleValue * 60); });
        }]];
    }
    [actions addObject:[UIAction actionWithTitle:SGL(@"End of track") image:nil identifier:nil handler:^(__unused UIAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (canSetSynaTimer()) SGSetSleepTimer(SGSleepTimerEndOfTrack, 0); });
    }]];
    [actions addObject:enter];
    if (SGSleepTimerCurrentMode() != SGSleepTimerOff) {
        [actions addObject:[UIAction actionWithTitle:SGL(@"Cancel timer") image:symbol(@"timer") identifier:nil
            handler:^(__unused UIAction *action) { SGSetSleepTimer(SGSleepTimerOff, 0); }]];
    }
    UIMenu *menu = [UIMenu menuWithTitle:SGL(@"Sleep timer") image:symbol(@"moon") identifier:@"syna.r8.sleep" options:0 children:actions];
    if (end) menu.subtitle = [NSString stringWithFormat:SGL(@"%ld minutes remaining"), (long)ceil(MAX(0, end.timeIntervalSinceNow) / 60)];
    else if (SGSleepTimerCurrentMode() == SGSleepTimerEndOfTrack) menu.subtitle = SGL(@"End of track");
    return menu;
}

static NSArray<UIMenuElement *> *playerItems(void) {
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray arrayWithObject:soundMenu()];
    NSArray *icons = @[@"photo", @"paintpalette", @"drop", @"play.rectangle.on.rectangle",
                       @"waveform", @"circle.fill", @"photo.on.rectangle"];
    NSMutableArray *modes = [NSMutableArray array];
    SGRPlayerBackgroundKind current = SGREffectiveBackground();
    BOOL hideMotion = SGFlag(SGRKeyHideMissing, NO) && SGRNoMotionForCurrentTrack();
    NSArray *names = @[@"Still", @"Colors", @"Fluid", @"Animated artwork", @"Music visualizer", @"Black background", @"Personal photo"];
    if (hideMotion && current == SGRPlayerBackgroundAnimated) hideMotion = NO;
    for (NSInteger index = SGRPlayerBackgroundStill; index <= SGRPlayerBackgroundPhoto; index++) {
        SGRPlayerBackgroundKind kind = (SGRPlayerBackgroundKind)index;
        if (kind == SGRPlayerBackgroundAnimated && hideMotion) continue;
        UIAction *mode = [UIAction actionWithTitle:SGL(names[index])
            image:symbol(icons[index]) identifier:[NSString stringWithFormat:@"synatify.bg.%ld", (long)index] handler:^(__unused UIAction *action) {
                if (kind == SGRPlayerBackgroundPhoto && (!SGRPlayerPhoto() || current == kind)) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        SGRPlayerPickPhoto(^{ SGRPlayerMenuSetBackground(kind); });
                    });
                } else SGRPlayerMenuSetBackground(kind);
            }];
        if (kind != SGRPlayerBackgroundPhoto) mode.attributes |= keepOpen();
        mode.state = kind == current ? UIMenuElementStateOn : UIMenuElementStateOff;
        [modes addObject:mode];
    }
    UIMenu *background = [UIMenu menuWithTitle:SGL(@"Player background") image:symbol(@"photo.stack")
        identifier:@"syna.player.background" options:UIMenuOptionsSingleSelection children:modes];
    background.subtitle = SGL(names[current]);
    [items addObject:background];
    UIAction *shareLyrics = shareLyricsItem();
    if (shareLyrics) [items addObject:shareLyrics];
    NSString *track = SGKaraokePlayingTrack();
    if (SGPresentationLyrics(track).count) {
        [items addObject:[UIAction actionWithTitle:SGL(@"Edit translation") image:symbol(@"pencil") identifier:nil
            handler:^(__unused UIAction *action) {
                dispatch_async(dispatch_get_main_queue(), ^{ SGLibraryEditPlayingTranslation(track); });
            }]];
    }
    UIAction *lyrics = lyricsSourceItem(sg_moreButton);
    if (lyrics) [items addObject:lyrics];
    UIMenu *timing = lyricsTimingItem(nil);
    if (timing) [items addObject:timing];
    UIMenu *lab = SGMusicToolsMenu();
    if (lab) [items addObject:lab];
    [items addObject:customSleepTimerMenu()];
    NSString *localURI = SGURIString(SGPlayerState().track.URI);
    if (track.length && (SGLocalFileIs(localURI) || [localURI hasPrefix:@"spotify:track:"])) {
        [items addObject:[UIAction actionWithTitle:SGL(@"Add or edit lyrics") image:symbol(@"text.badge.plus") identifier:nil handler:^(__unused UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ SGPersonalOpen(track, NO); });
        }]];
    }
    if (SGLocalFileIs(localURI)) {
        [items addObject:[UIAction actionWithTitle:SGL(@"Edit local file info") image:symbol(@"square.and.pencil") identifier:nil handler:^(UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ SGLocalFilePresentEditor(SGTopController(),localURI); });
        }]];
        UIAction *direct=[UIAction actionWithTitle:SGL(@"Open matching file directly") image:symbol(@"arrow.up.forward.app") identifier:@"synatify.direct" handler:^(__unused UIAction *action) {
            NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
            [defaults setBool:!SGEnabled(SGKeyLocalFileDirectEditor) forKey:SGKeyLocalFileDirectEditor];
        }];
        direct.attributes |= keepOpen();
        direct.state=SGEnabled(SGKeyLocalFileDirectEditor) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [items addObject:direct];

    }
    UIMenuElement *download = downloadItem();
    if (download) [items addObject:download];
    return items;
}


static NSString *const kPlayerLayout = @"spotifyglass.redesign.player.menuLayoutR8";
static NSString *const kPlayerCatalog = @"spotifyglass.redesign.player.menuCatalogR8";

static NSDictionary *menuNames(void) {
    return @{@"musicTools":SGL(@"Music tools"), @"sleep":SGL(@"Sleep timer"), @"radio":SGL(@"Go to radio"), @"sharelyrics":SGL(@"Share lyrics"),
        @"edittranslation":SGL(@"Edit translation"), @"lyricsource":SGL(@"Lyrics Source"), @"timing":SGL(@"Lyrics timing"),
        @"sound":SGL(@"Speed, Pitch & Reverb"), @"background":SGL(@"Player background"), @"personalLyrics":SGL(@"Add or edit lyrics"),
        @"album":SGL(@"Go to album"),
        @"artist":SGL(@"Go to artist"), @"code":SGL(@"Show Spotify Code"), @"credits":SGL(@"View song credits"),
        @"localinfo":SGL(@"Edit local file info"), @"localvideo":SGL(@"Personal video artwork"), @"localdirect":SGL(@"Open matching file directly")};
}

static NSString *menuKey(UIMenuElement *item, BOOL ours) {
    if ([item isKindOfClass:UIMenu.class] && [((UIMenu *)item).identifier isEqual:@"synatify.music.tools"]) return @"musicTools";
    NSString *title = item.title ?: @"";
    if ([item isKindOfClass:UIMenu.class] && [((UIMenu *)item).identifier isEqual:@"syna.r8.sleep"]) return @"sleep";
    NSString *normalized = title.lowercaseString;
    if (!ours && ([normalized containsString:@"radio"] || [normalized isEqual:SGL(@"Go to radio").lowercaseString])) return @"radio";
    if ([normalized containsString:@"hẹn giờ"] || [normalized containsString:@"sleep timer"]) return @"sleep";
    NSDictionary *aliases = @{@"Share lyrics":@"sharelyrics",@"Lyrics Source":@"lyricsource",@"Lyrics timing":@"timing",
         @"Speed, Pitch & Reverb":@"sound",@"Show Animated Artwork":@"animated",@"Show Visualizer":@"visualizer",
         @"Show Fluid Artwork":@"fluid",@"Show Black":@"black",@"Go to album":@"album",@"Go to artist":@"artist",
         @"Show Spotify Code":@"code",@"View song credits":@"credits"};
    for (NSString *text in aliases) if ([title isEqual:text] || [title isEqual:SGL(text)]) return aliases[text];
    for (NSString *key in menuNames()) if ([title isEqual:menuNames()[key]]) return key;
    if (!title.length || title.length > 140) return nil;
    return [NSString stringWithFormat:@"%@:%@", ours ? @"syna" : @"spotify", title];
}

static NSArray<UIMenuElement *> *flattenMenu(NSArray<UIMenuElement *> *items) {
    NSMutableArray *out = [NSMutableArray array];
    for (UIMenuElement *item in items) {
        if ([item isKindOfClass:UIMenu.class] && (((UIMenu *)item).options & UIMenuOptionsDisplayInline))
            [out addObjectsFromArray:flattenMenu(((UIMenu *)item).children)];
        else [out addObject:item];
    }
    return out;
}

static NSArray *defaultMenuLayout(void) {
    NSMutableArray *layout = [NSMutableArray array];
    for (NSString *key in @[@"sleep",@"radio",@"sound",@"sharelyrics",@"edittranslation",@"lyricsource",@"timing",@"background",@"personalLyrics",@"localinfo",@"localvideo",@"musicTools"])
        [layout addObject:@{@"id":key,@"group":@0}];
    for (NSString *key in @[@"album",@"artist",@"credits",@"code"])
        [layout addObject:@{@"id":key,@"group":@1}];
    return layout;
}
static NSArray *menuLayout(void) {
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:kPlayerLayout];
    if (!saved) return defaultMenuLayout();
    NSArray *legacy = @[@"animated", @"visualizer", @"fluid", @"black"];
    NSMutableArray *layout = [NSMutableArray array];
    BOOL placed = NO;
    // Take the first visible old slot and respect an explicitly hidden group.
    NSDictionary *hidden = nil;
    for (NSDictionary *item in saved) {
        if (![legacy containsObject:item[@"id"]]) { [layout addObject:item]; continue; }
        if (placed) continue;
        NSDictionary *slot = @{@"id":@"background", @"group":item[@"group"] ?: @0};
        if ([slot[@"group"] integerValue] == 2) { hidden = slot; continue; }
        [layout addObject:slot];
        placed = YES;
    }
    if (!placed && hidden) [layout addObject:hidden];
    return layout;
}

// Menu actions are the original elements, including their live callbacks and enabled state.
NSArray<NSArray<UIMenuElement *> *> *SGRPlayerMenuParts(NSArray<UIMenuElement *> *ours, NSArray<UIMenuElement *> *native) {
    NSMutableDictionary *catalog = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kPlayerCatalog] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *elements = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array], *unknownMain = [NSMutableArray array], *unknownMore = [NSMutableArray array];
    UIMenuElement *nativeSleep = nil;
    for (NSUInteger source = 0; source < 2; source++) {
        for (UIMenuElement *element in flattenMenu(source ? native : ours)) {
            NSString *key = menuKey(element, !source);
            if (!key) { [(source ? unknownMore : unknownMain) addObject:element]; continue; }
            if (source && [key isEqual:@"sleep"]) { nativeSleep = element; continue; }
            if (elements[key]) continue;
            elements[key] = element;
            [order addObject:key];
            if (!menuNames()[key] && catalog.count < 150 && ![element.title containsString:@"Loading"]) catalog[key] = element.title;
        }
    }
    if (nativeSleep && SGPlayerState().sleepTimer.type && [elements[@"sleep"] isKindOfClass:UIMenu.class]) {
        UIMenu *timer = elements[@"sleep"];
        elements[@"sleep"] = [timer menuByReplacingChildren:[timer.children arrayByAddingObject:nativeSleep]];
    }
    NSDictionary *existing = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPlayerCatalog];
    if (catalog.count && ![existing isEqual:catalog]) [NSUserDefaults.standardUserDefaults setObject:catalog forKey:kPlayerCatalog];
    NSMutableArray *main = [NSMutableArray array], *more = [NSMutableArray array];
    for (NSDictionary *entry in menuLayout()) {
        NSString *key = entry[@"id"];
        UIMenuElement *element = elements[key];
        if (!element) continue;
        NSInteger group = [entry[@"group"] integerValue];
        if (group == 0) [main addObject:element];
        else if (group == 1) [more addObject:element];
        [elements removeObjectForKey:key];
    }
    for (NSString *key in order) if (elements[key]) {
        if ([key hasPrefix:@"spotify:"]) [more addObject:elements[key]];
        else [main addObject:elements[key]];
    }
    [main addObjectsFromArray:unknownMain]; [more addObjectsFromArray:unknownMore];
    return @[main, more];
}

@interface SGRPlayerMenuLayoutPage : SGPage
@end
@implementation SGRPlayerMenuLayoutPage {
    NSMutableArray<NSMutableArray<NSString *> *> *_groups;
    NSDictionary *_labels;
}
- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Customize song menu");
    return self;
}
- (void)loadLayout {
    _groups = [NSMutableArray arrayWithArray:@[[NSMutableArray array],[NSMutableArray array],[NSMutableArray array]]];
    NSMutableDictionary *labels = [menuNames() mutableCopy];
    [labels addEntriesFromDictionary:[NSUserDefaults.standardUserDefaults dictionaryForKey:kPlayerCatalog] ?: @{}];
    if (!SGMusicHasMenu()) [labels removeObjectForKey:@"musicTools"];
    _labels = labels;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *entry in menuLayout()) {
        NSString *key = entry[@"id"]; NSInteger group = [entry[@"group"] integerValue];
        if (!_labels[key] || group < 0 || group > 2 || [seen containsObject:key]) continue;
        [_groups[group] addObject:key]; [seen addObject:key];
    }
    for (NSString *key in [_labels.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (![seen containsObject:key])
        [_groups[[key hasPrefix:@"spotify:"] ? 1 : 0] addObject:key];
}
- (void)viewDidLoad {
    [super viewDidLoad]; [self loadLayout];
    self.tableView.editing = YES;
    self.tableView.allowsSelectionDuringEditing = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:SGL(@"Default") style:UIBarButtonItemStylePlain target:self action:@selector(reset)];
}
- (void)reset {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kPlayerLayout]; [self loadLayout]; [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 3; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return _groups[section].count; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return @[SGL(@"Main menu"),SGL(@"Inside More"),SGL(@"Hidden")][section]; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"menu-order");
    SGFillCell(cell, _labels[_groups[path.section][path.row]], nil, nil, @"line.3.horizontal");
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSString *key = _groups[path.section][path.row];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:_labels[key]
        message:SGL(@"Move to group") preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[SGL(@"Main menu"),SGL(@"Inside More"),SGL(@"Hidden")];
    for (NSUInteger group = 0; group < titles.count; group++) {
        if (group == (NSUInteger)path.section) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:titles[group] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [_groups[path.section] removeObject:key];
            [_groups[group] addObject:key];
            [self saveLayout];
            [table reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = [table cellForRowAtIndexPath:path];
    sheet.popoverPresentationController.sourceRect = sheet.popoverPresentationController.sourceView.bounds;
    SGPresentDark(sheet); [self presentViewController:sheet animated:YES completion:nil];
}
- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path { return NO; }
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSString *key = _groups[from.section][from.row];
    [_groups[from.section] removeObjectAtIndex:from.row];
    [_groups[to.section] insertObject:key atIndex:MIN((NSUInteger)to.row,_groups[to.section].count)];
    [self saveLayout];
}
- (void)saveLayout {
    NSMutableArray *layout = [NSMutableArray array];
    for (NSUInteger g = 0; g < _groups.count; g++) for (NSString *key in _groups[g]) [layout addObject:@{@"id":key,@"group":@(g)}];
    [NSUserDefaults.standardUserDefaults setObject:layout forKey:kPlayerLayout];
}
@end
UIViewController *SGRPlayerMenuLayoutSettings(void) { return [SGRPlayerMenuLayoutPage new]; }

#pragma mark - a hold on the lyrics button

// The song's lyrics source and timing where the lyrics are turned on, without the trip through the ⋯. Nothing comes
// up for a song with neither (an episode, lyrics off).
@interface SGRLyricsHoldMenu : NSObject <UIContextMenuInteractionDelegate>
@end

@implementation SGRLyricsHoldMenu
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    UIAction *source = lyricsSourceItem(interaction.view);
    if (source) [items addObject:source];
    UIMenu *timing = lyricsTimingItem(interaction);
    if (timing) [items addObject:timing];
    if (!items.count) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        return [UIMenu menuWithChildren:items];
    }];
}
@end

void SGRPlayerLyricsMenuWatch(UIView *button) {
    static char kHoldKey;
    if (objc_getAssociatedObject(button, &kHoldKey)) return;
    static SGRLyricsHoldMenu *menu;
    if (!menu) menu = [SGRLyricsHoldMenu new];
    UIContextMenuInteraction *hold = [[UIContextMenuInteraction alloc] initWithDelegate:menu];
    [button addInteraction:hold];
    objc_setAssociatedObject(button, &kHoldKey, hold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// What the player is playing, from its URI (spotify:track:…, spotify:episode:…, spotify:local:…): a podcast's
// sheet has other rows than a song's.
static NSString *sheetKind(void) {
    NSArray<NSString *> *parts = [SGURIString(SGPlayerState().track.URI) componentsSeparatedByString:@":"];
    return parts.count > 2 ? parts[1] : @"";
}

void SGRPlayerMenuWatch(UIView *button) {
    sg_moreButton = button;
    SGRSystemMenuWatch(button, ^NSArray<UIMenuElement *> *{ return playerItems(); }, ^NSString *{ return sheetKind(); });
}

// The AI DJ's sheet has rows of its own (feedback, language, voice), so it is kept apart from a song's.
void SGRDJPlayerMenuWatch(UIView *button) {
    sg_moreButton = button;
    SGRSystemMenuWatch(button, ^NSArray<UIMenuElement *> *{ return playerItems(); }, ^NSString *{ return @"dj"; });
}
