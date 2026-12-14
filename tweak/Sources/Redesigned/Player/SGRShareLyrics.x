#import <Photos/Photos.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdlib.h>

#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Player.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/Player/PlayerState.h"
#import "SGRShareLyrics.h"

static BOOL isVisible(UIView *view) {
    return view && view.window && !view.hidden && view.alpha > 0.01 && !CGRectIsEmpty(view.bounds);
}

static UIView *viewWithIdentifier(UIView *view, NSSet<NSString *> *identifiers) {
    if (!isVisible(view)) return nil;
    NSString *identifier = view.accessibilityIdentifier;
    if (identifier && [identifiers containsObject:identifier]) return view;
    for (UIView *child in view.subviews) {
        UIView *match = viewWithIdentifier(child, identifiers);
        if (match) return match;
    }
    return nil;
}

static void shareMessage(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(title) message:SGL(message)
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Done") style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static BOOL isNativeLyricsView(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name isEqual:@"Lyrics_FullscreenElementPageImpl.FullscreenView"] ||
           [name isEqual:@"Lyrics_FullscreenSingalongPageImpl.FullscreenView"] ||
           [name isEqual:@"_TtC32Lyrics_FullscreenElementPageImpl14FullscreenView"] ||
           [name isEqual:@"_TtC34Lyrics_FullscreenSingalongPageImpl14FullscreenView"];
}

static UIView *nativeLyrics(UIView *view) {
    if (!isVisible(view)) return nil;
    if (isNativeLyricsView(view)) return view;
    for (UIView *child in view.subviews.reverseObjectEnumerator) {
        UIView *fullscreen = nativeLyrics(child);
        if (fullscreen) return fullscreen;
    }
    return nil;
}

static BOOL activateControl(UIView *view) {
    if (!view.userInteractionEnabled) return NO;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        if (!control.enabled) return NO;
        UIControlEvents events = control.allControlEvents;
        UIControlEvents event = events & UIControlEventPrimaryActionTriggered ? UIControlEventPrimaryActionTriggered :
            events & UIControlEventTouchUpInside ? UIControlEventTouchUpInside : 0;
        if (event) {
            [control sendActionsForControlEvents:event];
            return YES;
        }
    }
    return [view accessibilityActivate];
}

static UIViewController *visibleController(void) {
    UIViewController *controller = SGTopController();
    while ([controller isKindOfClass:UINavigationController.class] &&
           ((UINavigationController *)controller).visibleViewController)
        controller = ((UINavigationController *)controller).visibleViewController;
    return controller;
}

static BOOL selectorView(UIView *view) {
    if (!isVisible(view)) return NO;
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"ShareSelectorPage"] || [name containsString:@"ShareSelectorView"] ||
        [name isEqual:@"Lyrics_SelectionImpl.LyricsPickerView"] || [name isEqual:@"_TtC20Lyrics_SelectionImpl16LyricsPickerView"]) return YES;
    NSString *identifier = view.accessibilityIdentifier;
    if ([identifier isEqual:@"sShareSelectorBackButton"] || [identifier isEqual:@"sShareSelectorContinue"]) return YES;
    for (UIView *child in view.subviews) if (selectorView(child)) return YES;
    return NO;
}

static NSUInteger shareRequest;

@interface SGRShareSelection : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic) NSUInteger index, count, step;
@end
@implementation SGRShareSelection
@end

static BOOL lyricCell(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"LyricsCell"] && ([name containsString:@"Lyrics_TextElement"] ||
        [name containsString:@"Lyrics_TextComponent"]);
}

static UITableView *pickerTable(UIView *view) {
    if (!isVisible(view)) return nil;
    if ([view isKindOfClass:UITableView.class]) {
        UITableView *table = (UITableView *)view;
        for (UITableViewCell *cell in table.visibleCells) if (lyricCell(cell)) return table;
    }
    for (UIView *child in view.subviews) {
        UITableView *found = pickerTable(child);
        if (found) return found;
    }
    return nil;
}

static BOOL displaysLine(UIView *view, NSString *folded) {
    if (!isVisible(view)) return NO;
    NSString *text = [view isKindOfClass:UILabel.class] ? [(UILabel *)view text] : view.accessibilityLabel;
    if (text.length && [SGLyricsBareText(text) isEqual:folded]) return YES;
    for (UIView *child in view.subviews) if (displaysLine(child, folded)) return YES;
    return NO;
}

static BOOL selectNativeLine(UITableView *table, NSIndexPath *path) {
    UITableViewCell *cell = [table cellForRowAtIndexPath:path];
    if (!lyricCell(cell) || !cell.userInteractionEnabled) return NO;
    if (cell.selected || (cell.accessibilityTraits & UIAccessibilityTraitSelected)) return YES;
    if (activateControl(cell)) return YES;
    id<UITableViewDelegate> delegate = table.delegate;
    if (![delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) return NO;
    if ([delegate respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)] &&
        ![[delegate tableView:table willSelectRowAtIndexPath:path] isEqual:path]) return NO;
    [table selectRowAtIndexPath:path animated:NO scrollPosition:UITableViewScrollPositionNone];
    [delegate tableView:table didSelectRowAtIndexPath:path];
    return YES;
}

// The picker belongs to Spotify. Match the actual text its cell presents before dispatching its own selection action.
static void preselectNativeLine(NSString *trackURI, NSUInteger request, SGRShareSelection *line, NSUInteger attempts) {
    if (!attempts || request != shareRequest || ![SGURIString(SGPlayerState().track.URI) isEqual:trackURI]) return;
    UIView *root = visibleController().viewIfLoaded;
    UITableView *table = selectorView(root) ? pickerTable(root) : nil;
    if (table && (table.dragging || table.decelerating || table.indexPathsForSelectedRows.count)) return;
    if (table.numberOfSections == 1 && [table numberOfRowsInSection:0] > 0) {
        NSInteger rows = [table numberOfRowsInSection:0];
        NSInteger expected = MIN((NSUInteger)rows - 1, line.index);
        if (line.count > 1 && rows != (NSInteger)line.count)
            expected = lround((double)line.index * (rows - 1) / (line.count - 1));
        NSIndexPath *best = nil;
        NSInteger distance = NSIntegerMax;
        for (NSIndexPath *path in table.indexPathsForVisibleRows) {
            UITableViewCell *cell = [table cellForRowAtIndexPath:path];
            if (!lyricCell(cell) || !displaysLine(cell, line.text)) continue;
            NSInteger delta = labs(path.row - expected);
            if (delta < distance) { distance = delta; best = path; }
        }
        if (best && (line.step >= 2 || distance == 0) && selectNativeLine(table, best)) return;
        if (line.step >= 9) {
            UIControl *next = (UIControl *)viewWithIdentifier(root, [NSSet setWithObject:@"sShareSelectorContinue"]);
            if ([next isKindOfClass:UIControl.class] && !next.enabled)
                shareMessage(visibleController(), @"Share lyrics", SGL(@"Select the lines to share in Spotify."));
            return;
        }
        static const NSInteger shifts[] = {0, 0, -6, 6, -12, 12, -20, 20, 0};
        NSInteger row = MAX(0, MIN(rows - 1, expected + shifts[line.step++]));
        [table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]
            atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 135 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        preselectNativeLine(trackURI, request, line, attempts - 1);
    });
}

@interface SGRShareReturn : NSObject
@property (nonatomic, weak) UIViewController *origin, *intermediate;
@property (nonatomic, weak) UIView *lyrics;
@property (nonatomic, strong) UIView *cover;
@property (nonatomic) BOOL observedSelector, sharePressed;
@property (nonatomic) CFTimeInterval observedCoverAt, deadline;
@end
@implementation SGRShareReturn
@end

static SGRShareReturn *shareReturn;

static void clearCover(SGRShareReturn *flow) {
    [flow.cover removeFromSuperview];
    flow.cover = nil;
}

static void clearShareReturn(void) {
    clearCover(shareReturn);
    shareReturn = nil;
}

static void closeIntermediate(SGRShareReturn *flow) {
    UIViewController *controller = visibleController();
    UIView *lyrics = flow.lyrics;
    if (!flow.origin || !isVisible(lyrics) ||
        (controller != flow.intermediate && nativeLyrics(controller.viewIfLoaded) != lyrics)) return;
    controller = flow.intermediate;
    UINavigationController *nav = controller.navigationController;
    NSArray *stack = nav.viewControllers;
    // When we can prove the intermediate page belongs to this flow, return quietly.
    if (nav.topViewController == controller && stack.count >= 2 && stack[stack.count - 2] == flow.origin) {
        [nav popViewControllerAnimated:NO];
    } else if (controller.presentingViewController == flow.origin) {
        [controller dismissViewControllerAnimated:NO completion:nil];
    } else if (nav.presentingViewController == flow.origin && nav.topViewController == controller) {
        [nav dismissViewControllerAnimated:NO completion:nil];
    } else {
        UIView *close = viewWithIdentifier(lyrics, [NSSet setWithArray:@[
            @"Components.UI.LyricsHeader.CloseButton", @"Components.UI.LyricsHeader.BackButton"]]);
        [UIView performWithoutAnimation:^{ activateControl(close); }];
    }

}

static void watchReturn(SGRShareReturn *flow) {
    if (shareReturn != flow) return;
    if (!flow.origin || !flow.intermediate || CACurrentMediaTime() >= flow.deadline) {
        clearShareReturn();
        return;
    }
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        UIViewController *front = visibleController();
        BOOL selectorVisible = selectorView(front.viewIfLoaded);
        BOOL nativeVisible = isVisible(flow.lyrics) && (front == flow.intermediate || nativeLyrics(front.viewIfLoaded) == flow.lyrics);
        if (front == flow.origin && !nativeVisible && !selectorVisible) {
            clearShareReturn();
            return;
        }
        // A separate selector is above the intermediate page; if Spotify embeds it
        // inside that page instead, remove our cosmetic cover so it can never obscure the picker.
        if (selectorVisible && (front == flow.intermediate || [front.viewIfLoaded isDescendantOfView:flow.intermediate.viewIfLoaded])) clearCover(flow);
        BOOL covered = !nativeVisible || selectorVisible;
        if (covered) {
            if (selectorVisible ||
                (flow.sharePressed && !nativeVisible && front != flow.origin && !SGIsAlertController(front)))
                flow.observedSelector = YES;
            flow.observedCoverAt = CACurrentMediaTime();
        } else if (flow.observedSelector && !front.transitionCoordinator) {
            [UIView performWithoutAnimation:^{ closeIntermediate(flow); }];
            clearShareReturn();
            return;
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        watchReturn(flow);
    });
}

static void offerCard(NSString *uri, NSUInteger request, SGRShareSelection *line) {
    if (request != shareRequest || ![SGURIString(SGPlayerState().track.URI) isEqual:uri]) return;
    UIViewController *host = visibleController();
    if (SGInt(SGRKeyShareMode, 0) == 1) {
        shareMessage(host, @"Share lyrics", @"Spotify's lyrics picker is unavailable for this track.");
        return;
    }
    if (!host.viewIfLoaded.window || host.presentedViewController) return;
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:SGL(@"Share lyrics")
        message:SGL(@"Spotify could not open its picker. Use a Synatify card instead?") preferredStyle:UIAlertControllerStyleAlert];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Synatify" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (request == shareRequest) SGRShowLyricCard(visibleController(), uri, line ? line.index : NSNotFound);
        });
    }]];
    [prompt addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(prompt);
    [host presentViewController:prompt animated:YES completion:nil];
}

static void activateNativeShare(NSString *trackURI, NSUInteger request, NSUInteger attempts, SGRShareSelection *line) {
    if (request != shareRequest || ![SGURIString(SGPlayerState().track.URI) isEqual:trackURI]) {
        if (request == shareRequest) clearShareReturn();
        return;
    }
    UIViewController *presenter = visibleController();
    UIView *lyrics = nativeLyrics(presenter.viewIfLoaded);
    SGRShareReturn *flow = shareReturn;
    if (lyrics && flow && !flow.lyrics) {
        UIResponder *owner = lyrics;
        while (owner && ![owner isKindOfClass:UIViewController.class]) owner = owner.nextResponder;
        flow.lyrics = lyrics;
        flow.intermediate = (UIViewController *)owner ?: presenter;
        if (flow.cover) {
            // Keep the previous player's appearance as the backing of the native
            // transition, without interacting with or changing Spotify's picker.
            UIView *container = flow.intermediate.viewIfLoaded;
            // Move the cover without animation; use its existing window coordinate system
            // and keep it a sibling of the lyrics so it cannot cover the native picker.
            [UIView performWithoutAnimation:^{
                [flow.cover removeFromSuperview];
                flow.cover.frame = container.bounds;
                flow.cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [container addSubview:flow.cover];
                [container layoutIfNeeded];
            }];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            watchReturn(flow);
        });
    }
    UIView *share = viewWithIdentifier(lyrics, [NSSet setWithArray:@[
        @"Components.UI.LyricsControlsView.ShareButton", @"Components.UI.LyricsControlsView.ShareChip"]]);
    if (activateControl(share)) {
        flow.sharePressed = YES;
        if (line) preselectNativeLine(trackURI, request, line, 24);
        return;
    }
    if (!attempts) {
        if (flow) closeIntermediate(flow);
        clearShareReturn();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            offerCard(trackURI, request, line);
        });
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        activateNativeShare(trackURI, request, attempts - 1, line);
    });
}

static void shareLyrics(NSString *trackURI, SGRShareSelection *line, BOOL confirmed) {
    if (![SGURIString(SGPlayerState().track.URI) isEqual:trackURI]) return;
    NSUInteger request = ++shareRequest;
    clearShareReturn();
    UIViewController *origin = visibleController();
    NSString *track = SGKaraokePlayingTrack();
    NSString *key = SGLyricsChosenSource(track);
    if (!SGPresentationLyrics(track).count || SGLyricsOff(track)) {
        shareMessage(origin, @"Share lyrics", @"This song has no lyrics.");
        return;
    }
    NSInteger method = SGInt(SGRKeyShareMode, 0);
    BOOL local = ![trackURI hasPrefix:@"spotify:track:"];
    if (local && method == 1) {
        shareMessage(origin, @"Share lyrics", @"Spotify cannot share a local file. Choose Automatic or Synatify.");
        return;
    }
    if (local || method == 2) {
        SGRShowLyricCard(origin, trackURI, line ? line.index : NSNotFound);
        return;
    }
    // An imported version must not suppress the real track's own picker.
    BOOL custom = SGMode(key) == SGSourcePersonal || [key isEqual:SGImportedLRCKey] ||
        (!key && SGImportedLRCLinkedTo(track)) || [SGLyricsCreditFor(track) isEqual:@"Imported LRC"];
    if (custom && method == 0 && !confirmed) {
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:SGL(@"Share lyrics")
            message:SGL(@"Spotify uses its own lyrics. Choose Synatify to share your edits.") preferredStyle:UIAlertControllerStyleAlert];
        UIAlertAction *spotify = [UIAlertAction actionWithTitle:@"Spotify" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (request == shareRequest) shareLyrics(trackURI, line, YES); });
        }];
        [picker addAction:spotify];
        picker.preferredAction = spotify;
        [picker addAction:[UIAlertAction actionWithTitle:@"Synatify" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (request == shareRequest) SGRShowLyricCard(visibleController(), trackURI, line ? line.index : NSNotFound);
            });
        }]];
        [picker addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(picker);
        [origin presentViewController:picker animated:YES completion:nil];
        return;
    }
    if (!nativeLyrics(origin.viewIfLoaded)) {
        NSURL *fullscreen = [NSURL URLWithString:@"spotify:lyrics:fullscreen"];
        if (SGSpotifyURIRoute(fullscreen, NULL) == SGLinkRouteNone) {
            offerCard(trackURI, request, line);
            return;
        }
        shareReturn = [SGRShareReturn new];
        shareReturn.origin = origin;
        shareReturn.deadline = CACurrentMediaTime() + 600;
        UIWindow *window = origin.viewIfLoaded.window;
        UIView *cover = [window snapshotViewAfterScreenUpdates:NO];
        if (cover) {
            cover.frame = window.bounds;
            cover.userInteractionEnabled = NO;
            cover.accessibilityElementsHidden = YES;
            [window addSubview:cover];
            shareReturn.cover = cover;
            // Even a failed route cannot leave a window-level snapshot blocking the view.
            SGRShareReturn *flow = shareReturn;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (flow.cover.superview == window || !flow.observedSelector) clearCover(flow);
            });
        }
        __block BOOL opened;
        [UIView performWithoutAnimation:^{ opened = SGOpenSpotifyURI(fullscreen); }];
        if (!opened) {
            clearShareReturn();
            offerCard(trackURI, request, line);
            return;
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        activateNativeShare(trackURI, request, 24, line);
    });
}

void SGRShareLyrics(NSString *trackURI) {
    shareLyrics(trackURI, nil, NO);
}

void SGRShareLyricsLine(NSString *trackURI, NSString *text, NSUInteger index, NSUInteger count) {
    NSString *folded = SGLyricsBareText(text);
    if (!folded.length || index >= count) return;
    SGRShareSelection *line = [SGRShareSelection new];
    line.text = folded;
    line.index = index;
    line.count = count;
    SGRPlayerAfterLandscape(^{
        shareLyrics(trackURI, line, NO);
    });
}

static UIImage *snapshotCard(UIView *card) {
    if (!isVisible(card)) return nil;
    CGSize size = card.bounds.size;
    if (size.width < 50 || size.height < 50) return nil;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    __block BOOL drew = NO;
    UIImage *image = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        drew = [card drawViewHierarchyInRect:(CGRect){CGPointZero, size} afterScreenUpdates:NO];
    }];
    return drew ? image : nil;
}

static void saveCard(UIViewController *controller, UIButton *button, UIView *card) {
    UIImage *image = snapshotCard(card);
    if (!image) {
        shareMessage(controller, @"Save image", @"The lyric card could not be saved.");
        return;
    }
    button.enabled = NO;
    __weak UIViewController *weakController = controller;
    __weak UIButton *weakButton = button;
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
        if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
            dispatch_async(dispatch_get_main_queue(), ^{
                weakButton.enabled = YES;
                shareMessage(weakController, @"Save image", @"Allow Spotify to add photos in iPhone Settings.");
            });
            return;
        }
        [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:image];
        } completionHandler:^(BOOL success, __unused NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                weakButton.enabled = YES;
                shareMessage(weakController, @"Save image", success ? @"Lyric card saved to Photos." : @"The lyric card could not be saved.");
            });
        }];
    }];
}

static char saveButtonKey;

static UIView *singleLyricsCard(UIView *root) {
    // In 9.1.90 ShareLyricsForegroundView owns a single lyricsCard, even when its
    // accessibility identifier is on an accessibility element instead of a UIView.
    if (!isVisible(root)) return nil;
    NSString *name = NSStringFromClass(root.class);
    if ([name isEqual:@"Share_ECMKit.ShareLyricsForegroundView"] ||
        [name isEqual:@"_TtC12Share_ECMKit25ShareLyricsForegroundView"]) {
        UIView *onlyChild = nil;
        for (UIView *child in root.subviews) {
            if (!isVisible(child)) continue;
            if (onlyChild) return nil;
            onlyChild = child;
        }
        return onlyChild;
    }
    for (UIView *child in root.subviews) {
        UIView *card = singleLyricsCard(child);
        if (card) return card;
    }
    return nil;
}

static UIView *lyricCard(UIView *root) {
    return viewWithIdentifier(root, [NSSet setWithObject:@"Components.UI.LyricsSharingCard"]) ?: singleLyricsCard(root);
}

static void attachSaveButton(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    UIView *card = lyricCard(root);
    UIButton *button = objc_getAssociatedObject(controller, &saveButtonKey);
    if (!card) {
        button.hidden = YES;
        return;
    }
    if (!button) {
        __weak UIViewController *weakController = controller;
        button = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            UIViewController *presenter = weakController;
            if (!presenter) return;
            UIButton *sender = objc_getAssociatedObject(presenter, &saveButtonKey);
            saveCard(presenter, sender, lyricCard(presenter.viewIfLoaded));
        }]];
        UIButtonConfiguration *configuration = UIButtonConfiguration.grayButtonConfiguration;
        configuration.title = SGL(@"Save image");
        configuration.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
        configuration.imagePadding = 6;
        configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        button.configuration = configuration;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        objc_setAssociatedObject(controller, &saveButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [root addSubview:button];
        [NSLayoutConstraint activateConstraints:@[
            [button.trailingAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.trailingAnchor constant:-10],
            [button.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor constant:6],
            [button.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        ]];
    }
    button.hidden = NO;
}

%group SGRShareLyricsPhoto
%hook SGRSpotifyLyricsShare
- (void)viewDidLayoutSubviews {
    %orig;
    attachSaveButton((UIViewController *)self);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    Class share = NSClassFromString(@"Share_LyricsImpl.LyricsShareFormatViewController");
    if (!share) share = NSClassFromString(@"_TtC16Share_LyricsImpl31LyricsShareFormatViewController");
    if ([share isSubclassOfClass:UIViewController.class]) {
        %init(SGRShareLyricsPhoto, SGRSpotifyLyricsShare=share);
    }
}
