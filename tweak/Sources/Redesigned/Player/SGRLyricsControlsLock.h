#import <UIKit/UIKit.h>
#import "SGRLyricsLockPolicy.h"

#define SGRKeyLyricsControlLock @"spotifyglass.redesign.lyrics.controlsLock"
#define SGRKeyLyricsControlGesture @"spotifyglass.redesign.lyrics.controlsLockGesture"
#define SGRKeyLyricsControlIndicator @"spotifyglass.redesign.lyrics.controlsLockIndicator"
#define SGRKeyLyricsControlAutoHide @"spotifyglass.redesign.lyrics.controlsLockIconAutoHide"

SGRLyricsControlMode SGRLyricsControlModeStored(void);
SGRLyricsLockGesture SGRLyricsLockGestureStored(void);
void SGRLyricsControlToggle(BOOL currentlyHidden);
// Posted on main after a choice, gesture or display option is stored.
extern NSString *const SGRLyricsControlLockDidChangeNotification;
void SGRLyricsControlLockChanged(void);

// Only the upper trailing corner is interactive. Keep the full lyrics height.
CGRect SGRLyricsLockContentRect(CGRect lyricsRect);
CGRect SGRLyricsLockTargetRect(CGRect lyricsRect);

@interface SGRLyricsControlsLockView : UIView
@property (nonatomic, copy) void (^activated)(void);
- (void)refresh;
- (void)revealIndicator;
@end
