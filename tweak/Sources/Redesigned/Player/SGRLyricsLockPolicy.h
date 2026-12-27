// The persisted values and visibility decision, independent of UIKit and of the
// orientation of the player. Keep the numeric values compatible with Mod Settings.
#ifndef SGR_LYRICS_LOCK_POLICY_H
#define SGR_LYRICS_LOCK_POLICY_H
#include <stdbool.h>

typedef enum {
    SGRLyricsControlsAutomatic = 0,
    SGRLyricsControlsVisible = 1,
    SGRLyricsControlsHidden = 2,
} SGRLyricsControlMode;

typedef enum {
    SGRLyricsLockDoubleTap = 0,
    SGRLyricsLockTripleTap = 1,
    SGRLyricsLockHold = 2,
    SGRLyricsLockSingleTap = 3,
} SGRLyricsLockGesture;

static inline SGRLyricsControlMode SGRLyricsControlModeFrom(long value) {
    return value == SGRLyricsControlsVisible || value == SGRLyricsControlsHidden
        ? (SGRLyricsControlMode)value : SGRLyricsControlsAutomatic;
}

static inline SGRLyricsLockGesture SGRLyricsLockGestureFrom(long value) {
    return value == SGRLyricsLockDoubleTap || value == SGRLyricsLockHold || value == SGRLyricsLockSingleTap
        ? (SGRLyricsLockGesture)value : SGRLyricsLockTripleTap;
}

static inline bool SGRLyricsControlsUseAutomatic(SGRLyricsControlMode mode) {
    return mode == SGRLyricsControlsAutomatic;
}

// A safety/lifecycle override can bring the controls back without changing the
// saved lock. With a manual lock, a timer, scroll, or ordinary tap cannot change it.
static inline bool SGRLyricsControlsShouldHide(SGRLyricsControlMode mode, bool automaticHidden, bool forceVisible) {
    if (forceVisible) return false;
    if (mode == SGRLyricsControlsVisible) return false;
    if (mode == SGRLyricsControlsHidden) return true;
    return automaticHidden;
}

// In Automatic, the first gesture pins the opposite of what is currently shown.
// After that, toggle the saved manual mode, even if VoiceOver temporarily showed
// the controls. A second gesture never accidentally returns to the automatic timer.
static inline SGRLyricsControlMode SGRLyricsControlsToggle(SGRLyricsControlMode mode, bool currentlyHidden) {
    if (mode == SGRLyricsControlsHidden) return SGRLyricsControlsVisible;
    if (mode == SGRLyricsControlsVisible) return SGRLyricsControlsHidden;
    return currentlyHidden ? SGRLyricsControlsVisible : SGRLyricsControlsHidden;
}

static inline unsigned SGRLyricsLockTapCount(SGRLyricsLockGesture gesture) {
    return gesture == SGRLyricsLockSingleTap ? 1u : gesture == SGRLyricsLockDoubleTap ? 2u : gesture == SGRLyricsLockTripleTap ? 3u : 0u;
}

typedef struct { double x, y, width, height; } SGRLyricsLockRect;
typedef struct { SGRLyricsLockRect lines, target; } SGRLyricsLockLayout;

// The touch strip and the lyrics are disjoint, even on a narrow or temporarily
// undersized layout during an orientation change. Keep the glyph's target 44pt.
static inline SGRLyricsLockLayout SGRLyricsLockLayoutFor(SGRLyricsLockRect panel) {
    double width = panel.width > 0 ? panel.width : 0;
    double height = panel.height > 0 ? panel.height : 0;
    double strip = height < 44 ? height : 44;
    SGRLyricsLockLayout layout = {
        { panel.x, panel.y + strip, width, height - strip },
        { panel.x, panel.y, width, strip },
    };
    return layout;
}
// Keep the previous layout available to older hosts. Only the corner owns touches.
static inline SGRLyricsLockLayout SGRLyricsFloatingLock(SGRLyricsLockRect panel) {
    SGRLyricsLockLayout l = SGRLyricsLockLayoutFor(panel);
    l.lines.y = panel.y;
    l.lines.height += l.target.height;
    if (l.target.width > 44) {
        l.target.x += l.target.width - 44;
        l.target.width = 44;
    }
    return l;
}
#endif
