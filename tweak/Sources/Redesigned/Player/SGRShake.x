#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Sing/Sing.h"
#import "Player.h"
#import "SGRShake.h"
#import "SGRShakePolicy.h"
#import <QuartzCore/QuartzCore.h>
#include <stdlib.h>

SGModSection *SGRShakeSection(void) {
    SGModRow *enabled=SGOptionRow(@"Shake to control", @"Only while Spotify is visible and unlocked", SGRKeyShakeEnabled);
    SGModRow *action=SGChoiceRow(@"Shake action",nil,SGRKeyShakeAction,
        @[@"Next track",@"Previous track",@"Play / pause",@"Random upcoming track",@"Shuffle",
          @"Open or close lyrics",@"Lyrics control lock",@"Karaoke"],0);
    SGModRow *scope=SGChoiceRow(@"Shake scope",nil,SGRKeyShakeScope,
        @[@"Now playing only",@"Lyrics only",@"Throughout Spotify"],0);
    action.waitsOn=scope.waitsOn=SGRKeyShakeEnabled;
    return SGSection(@"Motion gestures",@[enabled,action,scope]);
}

static BOOL shakeAction(UIWindow *window) {
    if (!SGFlag(SGRKeyShakeEnabled,NO) || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        !window.isKeyWindow || window.windowScene.activationState != UISceneActivationStateForegroundActive) return NO;
    UIViewController *front=SGTopController();
    if (!front.viewIfLoaded.window || [front isKindOfClass:UIAlertController.class]) return NO;
    if (SGFirstView(window,^BOOL(UIView *view) {
        return view.isFirstResponder && ([view isKindOfClass:UITextField.class] || [view isKindOfClass:UITextView.class] ||
            [view conformsToProtocol:@protocol(UITextInput)]);
    })) return NO;
    BOOL player=SGClassNamed(front.class,@"NowPlayingViewController");
    BOOL lyrics=player && SGRPlayerLyricsOpen();
    NSInteger scope=SGInt(SGRKeyShakeScope,0), action=SGInt(SGRKeyShakeAction,0);
    if (!SGRShakeAllowed(true,true,false,player,lyrics,scope,action)) return NO;
    SPTPlayerState *state=SGPlayerState();
    id<SPTPlayer> core=SGPlayer();
    if (!state.track || !core) return NO;
    static CFTimeInterval last;
    CFTimeInterval now=CACurrentMediaTime();
    if (SGRShakeCoolingDown(last,now)) return YES;
    BOOL done=YES;
    switch (action) {
        case 0: if ([core respondsToSelector:@selector(skipToNextTrackWithOptions:)]) [core skipToNextTrackWithOptions:nil]; else done=NO; break;
        case 1: if ([core respondsToSelector:@selector(skipToPreviousTrackWithOptions:)]) [core skipToPreviousTrackWithOptions:nil]; else done=NO; break;
        case 2: if (state.isPaused) [core resume:nil]; else [core pause:nil]; break;
        case 3: {
            // Spotify owns this class; resolve it at runtime instead of linking a private class symbol.
            Class trackClass=NSClassFromString(@"SPTPlayerTrack");
            id future=[state respondsToSelector:@selector(future)] ? state.future : nil;
            NSMutableArray<SPTPlayerTrack *> *tracks=[NSMutableArray array];
            if (trackClass && [future isKindOfClass:NSArray.class]) for (id track in future)
                if ([track isKindOfClass:trackClass]) [tracks addObject:track];
            if (tracks.count && [core respondsToSelector:@selector(skipToNextTrackWithOptions:track:)])
                [core skipToNextTrackWithOptions:nil track:tracks[arc4random_uniform((uint32_t)tracks.count)]];
            else done=NO;
            break;
        }
        case 4: [core setShufflingContext:!state.options.shufflingContext]; break;
        case 5: if (SGRPlayerLyricsCanOpen()) SGRPlayerToggleLyrics(); else done=NO; break;
        case 6: SGRPlayerToggleLyricsLock(); break;
        case 7: if (SGSingOn() || SGSingModelCurrentState()==SGSingModelReady) SGSetSingOn(!SGSingOn()); else done=NO; break;
        default: done=NO; break;
    }
    if (done) { last=now; [[[UISelectionFeedbackGenerator alloc] init] selectionChanged]; }
    return done;
}

%hook UIWindow
- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
    if (motion==UIEventSubtypeMotionShake && shakeAction(self)) return;
    %orig;
}
%end
%ctor {
    if (!SGRedesignedUI()) return;
    %init;
}
