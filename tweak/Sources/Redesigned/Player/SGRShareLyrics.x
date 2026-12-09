#import <Photos/Photos.h>
#import <objc/runtime.h>

#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Navigation/Links.h"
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
    if ([name containsString:@"ShareSelectorPage"] || [name containsString:@"ShareSelectorView"]) return YES;
    NSString *identifier = view.accessibilityIdentifier;
    if ([identifier isEqual:@"sShareSelectorBackButton"] || [identifier isEqual:@"sShareSelectorContinue"]) return YES;
    for (UIView *child in view.subviews) if (selectorView(child)) return YES;
    return NO;
}

@interface SGRShareReturn : NSObject
@property (nonatomic, weak) UIViewController *origin, *intermediate;
@property (nonatomic, weak) UIView *lyrics;
@property (nonatomic) BOOL observedSelector, sharePressed;
@property (nonatomic) CFTimeInterval observedCoverAt, deadline;
@end
@implementation SGRShareReturn
@end

static SGRShareReturn *shareReturn;
static NSUInteger shareRequest;

static void closeIntermediate(SGRShareReturn *flow) {
    UIViewController *controller = visibleController();
    UIView *lyrics = flow.lyrics;
    if (!flow.origin || !isVisible(lyrics) ||
        (controller != flow.intermediate && nativeLyrics(controller.viewIfLoaded) != lyrics)) return;
    controller = flow.intermediate;
    UIView *close = viewWithIdentifier(lyrics, [NSSet setWithArray:@[
        @"Components.UI.LyricsHeader.CloseButton", @"Components.UI.LyricsHeader.BackButton"]]);
    if (activateControl(close)) return;
    UINavigationController *nav = controller.navigationController;
    NSArray *stack = nav.viewControllers;
    if (nav.topViewController == controller && stack.count >= 2 && stack[stack.count - 2] == flow.origin) {
        [nav popViewControllerAnimated:YES];
    } else if (controller.presentingViewController == flow.origin) {
        [controller dismissViewControllerAnimated:YES completion:nil];
    } else if (nav.presentingViewController == flow.origin && nav.topViewController == controller) {
        [nav dismissViewControllerAnimated:YES completion:nil];
    }
}

static void watchReturn(SGRShareReturn *flow) {
    if (shareReturn != flow) return;
    if (!flow.origin || !flow.intermediate || CACurrentMediaTime() >= flow.deadline) {
        shareReturn = nil;
        return;
    }
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        UIViewController *front = visibleController();
        BOOL selectorVisible = selectorView(front.viewIfLoaded);
        BOOL nativeVisible = isVisible(flow.lyrics) && (front == flow.intermediate || nativeLyrics(front.viewIfLoaded) == flow.lyrics);
        if (front == flow.origin && !nativeVisible && !selectorVisible) {
            shareReturn = nil;
            return;
        }
        BOOL covered = !nativeVisible || selectorVisible;
        if (covered) {
            if (selectorVisible ||
                (flow.sharePressed && !nativeVisible && front != flow.origin && !SGIsAlertController(front)))
                flow.observedSelector = YES;
            flow.observedCoverAt = CACurrentMediaTime();
        } else if (flow.observedSelector && !front.transitionCoordinator &&
                   CACurrentMediaTime() - flow.observedCoverAt >= 0.30) {
            shareReturn = nil;
            closeIntermediate(flow);
            return;
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        watchReturn(flow);
    });
}

static void activateNativeShare(NSString *trackURI, NSUInteger request, NSUInteger attempts) {
    if (request != shareRequest || ![SGURIString(SGPlayerState().track.URI) isEqual:trackURI]) {
        if (request == shareRequest) shareReturn = nil;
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            watchReturn(flow);
        });
    }
    UIView *share = viewWithIdentifier(lyrics, [NSSet setWithArray:@[
        @"Components.UI.LyricsControlsView.ShareButton", @"Components.UI.LyricsControlsView.ShareChip"]]);
    if (activateControl(share)) {
        flow.sharePressed = YES;
        return;
    }
    if (!attempts) {
        if (!lyrics) {
            shareReturn = nil;
            shareMessage(presenter, @"Share lyrics", @"Spotify's lyrics picker is unavailable for this track.");
        }
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        activateNativeShare(trackURI, request, attempts - 1);
    });
}

void SGRShareLyrics(NSString *trackURI) {
    if (![SGURIString(SGPlayerState().track.URI) isEqual:trackURI]) return;
    NSUInteger request = ++shareRequest;
    shareReturn = nil;
    UIViewController *origin = visibleController();
    if (!nativeLyrics(origin.viewIfLoaded)) {
        NSURL *fullscreen = [NSURL URLWithString:@"spotify:lyrics:fullscreen"];
        if (SGSpotifyURIRoute(fullscreen, NULL) == SGLinkRouteNone || !SGOpenSpotifyURI(fullscreen)) {
            shareMessage(origin, @"Share lyrics", @"Spotify's lyrics picker is unavailable for this track.");
            return;
        }
        shareReturn = [SGRShareReturn new];
        shareReturn.origin = origin;
        shareReturn.deadline = CACurrentMediaTime() + 600;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        activateNativeShare(trackURI, request, 18);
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
