#include <assert.h>
#include <stdio.h>
#include "Redesigned/Player/SGRLyricsLockPolicy.h"

static void checkLayout(SGRLyricsLockRect panel) {
    SGRLyricsLockLayout layout = SGRLyricsLockLayoutFor(panel);
    assert(layout.target.width >= 0 && layout.target.width == panel.width);
    assert(layout.target.height >= 0 && layout.target.height <= 44);
    assert(layout.target.x >= panel.x && layout.target.y == panel.y);
    assert(layout.target.x + layout.target.width == panel.x + panel.width);
    assert(layout.target.y + layout.target.height == layout.lines.y);
    assert(layout.lines.height >= 0 && layout.lines.y + layout.lines.height == panel.y + panel.height);
    assert(layout.lines.width == panel.width && layout.lines.x == panel.x);
    if (panel.width >= 44 && panel.height >= 44) assert(layout.target.width == panel.width && layout.target.height == 44);
}

int main(void) {
    assert(SGRLyricsControlModeFrom(-1) == SGRLyricsControlsAutomatic);
    assert(SGRLyricsControlModeFrom(17) == SGRLyricsControlsAutomatic);
    assert(SGRLyricsControlModeFrom(0) == SGRLyricsControlsAutomatic);
    assert(SGRLyricsControlModeFrom(1) == SGRLyricsControlsVisible);
    assert(SGRLyricsControlModeFrom(2) == SGRLyricsControlsHidden);
    assert(SGRLyricsLockGestureFrom(-1) == SGRLyricsLockTripleTap);
    assert(SGRLyricsLockGestureFrom(17) == SGRLyricsLockTripleTap);
    assert(SGRLyricsLockTapCount(SGRLyricsLockGestureFrom(0)) == 2);
    assert(SGRLyricsLockTapCount(SGRLyricsLockGestureFrom(1)) == 3);
    assert(SGRLyricsLockTapCount(SGRLyricsLockGestureFrom(2)) == 0);
    assert(SGRLyricsLockTapCount(SGRLyricsLockGestureFrom(3)) == 1);
    checkLayout((SGRLyricsLockRect){0, 220, 402, 330}); // portrait, controls visible
    checkLayout((SGRLyricsLockRect){0, 59, 402, 749}); // portrait, only lyrics
    checkLayout((SGRLyricsLockRect){340, 0, 464, 390}); // landscape column
    checkLayout((SGRLyricsLockRect){20, 50, 15, 12}); // intermediate rotation
    checkLayout((SGRLyricsLockRect){0, 0, 0, 0});

    // Timer expiry, scroll up/down, ordinary wake tap, pause or a resumed track
    // all feed a requested visibility in automatic mode. A manual lock wins over
    // every such input in both orientations. Only lifecycle/accessibility may
    // temporarily show the UI, without changing the stored choice.
    for (int m = 0; m < 3; ++m) {
        SGRLyricsControlMode mode = SGRLyricsControlModeFrom(m);
        assert(SGRLyricsControlsUseAutomatic(mode) == (m == 0));
        for (int request = 0; request < 2; ++request) {
            bool expected = mode == SGRLyricsControlsHidden ||
                (mode == SGRLyricsControlsAutomatic && request);
            assert(SGRLyricsControlsShouldHide(mode, request, false) == expected);
            assert(!SGRLyricsControlsShouldHide(mode, request, true));
        }
    }
    assert(SGRLyricsControlsToggle(SGRLyricsControlsAutomatic, false) == SGRLyricsControlsHidden);
    assert(SGRLyricsControlsToggle(SGRLyricsControlsAutomatic, true) == SGRLyricsControlsVisible);
    // If VoiceOver has made a locked-hidden display visible, the next gesture
    // still unlocks it instead of selecting the same hidden mode again.
    assert(SGRLyricsControlsToggle(SGRLyricsControlsHidden, false) == SGRLyricsControlsVisible);
    assert(SGRLyricsControlsToggle(SGRLyricsControlsVisible, true) == SGRLyricsControlsHidden);
    SGRLyricsControlMode mode = SGRLyricsControlsHidden;
    for (int i = 0; i < 100; ++i) {
        bool hidden = SGRLyricsControlsShouldHide(mode, i % 2, false);
        assert(hidden == (i % 2 == 0));
        mode = SGRLyricsControlsToggle(mode, hidden);
    }
    assert(mode == SGRLyricsControlsHidden);
    puts("PASS lyrics control lock: valid prefs, exclusive gestures, disjoint touch layout, automatic/manual/safety events, 100 toggles");
    return 0;
}
