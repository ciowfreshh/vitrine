#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SleepTimer.h"
#include <math.h>

static char kCustomButton,kTimerInset;
static BOOL spotifyTimerActive(void) {
    SPTPlayerState *state=SGPlayerState();
    SPTSleepTimer *timer=[state respondsToSelector:@selector(sleepTimer)]?state.sleepTimer:nil;
    return [timer respondsToSelector:@selector(type)] && timer.type!=0;
}
static void timerAlert(UIViewController *host) {
    if (!host.viewIfLoaded.window || host.presentedViewController) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:SGL(@"Sleep timer")
        message:spotifyTimerActive()?SGL(@"Cancel the current Spotify timer in the controls below before setting a new one."):SGL(@"Enter minutes before music pauses.")
        preferredStyle:UIAlertControllerStyleAlert];
    if (!spotifyTimerActive()) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *field){field.keyboardType=UIKeyboardTypeNumberPad;field.placeholder=SGL(@"Minutes");}];
        __weak UIAlertController *weakAlert=a;
        [a addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            NSString *text=weakAlert.textFields.firstObject.text?:@"";
            NSScanner *scanner=[NSScanner scannerWithString:text];
            long long minutes=0;
            if ([scanner scanLongLong:&minutes] && scanner.isAtEnd && minutes>=1 && minutes<=1440 && !spotifyTimerActive()) {
                SGSetSleepTimer(SGSleepTimerAtTime,minutes*60.0);
                [host.view setNeedsLayout];
            } else dispatch_async(dispatch_get_main_queue(),^{
                UIAlertController *error=[UIAlertController alertControllerWithTitle:SGL(@"Invalid minutes") message:SGL(@"Enter a positive whole number.") preferredStyle:UIAlertControllerStyleAlert];
                [error addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
                SGPresentDark(error);
                if (host.viewIfLoaded.window && !host.presentedViewController) [host presentViewController:error animated:YES completion:nil];
            });
        }]];
    }
    if (SGSleepTimerCurrentMode()!=SGSleepTimerOff)
        [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel timer") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){SGSetSleepTimer(SGSleepTimerOff,0);[host.view setNeedsLayout];}]];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a);[host presentViewController:a animated:YES completion:nil];
}
static void placeTimer(UIViewController *host) {
    UIView *root=host.viewIfLoaded; if (!root || CGRectGetHeight(root.bounds)<200) return;
    UIScrollView *list=(UIScrollView *)SGFirstView(root,^BOOL(UIView *view){return [view isKindOfClass:UICollectionView.class] || [view isKindOfClass:UITableView.class];});
    if (!list) return;  // do not overlay a layout this Spotify version has not supplied
    // Use a scrollable footer space, not Spotify's own option cells. Preserve the native timer.
    NSNumber *old=objc_getAssociatedObject(list,&kTimerInset);
    if (!old || fabs(list.contentInset.bottom-old.doubleValue)>.5) {
        UIEdgeInsets inset=list.contentInset; inset.bottom+=56;
        objc_setAssociatedObject(list,&kTimerInset,@(inset.bottom),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        list.contentInset=inset;
    }
    UIButton *button=objc_getAssociatedObject(root,&kCustomButton);
    if (!button) {
        button=[UIButton buttonWithType:UIButtonTypeSystem];
        button.layer.cornerRadius=14;button.backgroundColor=UIColor.secondarySystemBackgroundColor;
        button.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        __weak UIViewController *weakHost=host;
        [button addAction:[UIAction actionWithHandler:^(__unused UIAction *action){ timerAlert(weakHost); }] forControlEvents:UIControlEventTouchUpInside];
        [root addSubview:button];
        objc_setAssociatedObject(root,&kCustomButton,button,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSDate *end=SGSleepTimerEnd();
    NSString *title=end?[NSString stringWithFormat:@"%@ · %@",SGL(@"Enter custom minutes"),[NSString stringWithFormat:SGL(@"%ld minutes remaining"),(long)ceil(MAX(0,end.timeIntervalSinceNow)/60.0)]]:SGL(@"Enter custom minutes");
    if (![button.currentTitle isEqual:title]) [button setTitle:title forState:UIControlStateNormal];
    button.frame=CGRectMake(16,root.bounds.size.height-root.safeAreaInsets.bottom-48,MAX(0,root.bounds.size.width-32),44);
    [root bringSubviewToFront:button];
}
%hook _TtC30PlaybackControl_SleepTimerImpl21OptionsViewController
- (void)viewDidLayoutSubviews { %orig; placeTimer((UIViewController *)self); }
%end
@interface SGRQueueTimerWatch : NSObject <SGPlayerStateObserver>
@end
@implementation SGRQueueTimerWatch
- (void)playerStateDidChange:(SPTPlayerState *)state { [self playerStateDidReport:state]; }
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (SGSleepTimerCurrentMode()!=SGSleepTimerOff && spotifyTimerActive()) SGSetSleepTimer(SGSleepTimerOff,0);
}
@end
%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    static SGRQueueTimerWatch *watch;
    watch=[SGRQueueTimerWatch new]; SGAddPlayerStateObserver(watch);
}
