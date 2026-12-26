#include <assert.h>
#include "Shared/Lyrics/SGCueGeometry.h"
#include <stdio.h>
#include "Shared/MusicTools/SGMusicPolicy.h"
#include "Redesigned/Playlist/SGRSwipePolicy.h"
#include "Redesigned/Player/SGRLyricsLockPolicy.h"
int main(void) {
    assert(SGRSwipeRGB("#Fa2D48")==0xfa2d48 && SGRSwipeRGB("000000")==0 && SGRSwipeRGB("FFFFFF")==0xffffff);
    assert(SGRSwipeRGB(NULL)<0 && SGRSwipeRGB("ff")<0 && SGRSwipeRGB("12345G")<0);
    assert(SGRSwipeRGB("#1234567")<0 && SGRSwipeRGB("0x6666")<0);
    assert(!SGRSwipeHorizontal(20,22) && !SGRSwipeHorizontal(0,32) && !SGRSwipeHorizontal(4,0));
    assert(SGRSwipeHorizontal(35,0) && SGRSwipeHorizontal(-110,32) && !SGRSwipeHorizontal(NAN,1));
    for (int sign=-1;sign<=1;sign+=2) {
        assert(!SGRSwipeLevel(400,sign*79,true));
        assert(SGRSwipeLevel(400,sign*81,true)==1);
        assert(SGRSwipeLevel(400,sign*180,true)==2);
        assert(SGRSwipeLevel(400,sign*180,false)==1);
    }
    for (int i=0;i<64;i++) {
        assert(!SGMusicFeature(0,i));
        assert(SGMusicFeature(UINT64_C(1)<<i,i));
        assert(!SGMusicFeature(UINT64_C(1)<<i,(i+1)%64));
    }
    assert(!SGMusicFeature(UINT64_MAX,64));
    assert(!SGMusicInterval(-1,1000,3000) && !SGMusicInterval(0,999,3000));
    assert(!SGMusicInterval(2000,1000,3000) && !SGMusicInterval(1000,6000,3000));
    assert(SGMusicInterval(1000,2000,3000));
    assert(!SGMusicShouldLoop(1999,1000,2000,3000,true));
    assert(!SGMusicShouldLoop(2100,1000,2000,3000,false));
    assert(SGMusicShouldLoop(2000,1000,2000,3000,true));
    // Four independent combinations, including wrapping and toggling the
    // backing between two translated lines after a seek.
    for (int i=0;i<1000;++i) {
        double words=42+(i%5)*22, gloss=5.5+(i%3)*17, harmony=4+(i%4)*15;
        for (int flags=0;flags<4;flags++) {
            SGCueGeometry g=SGCueLayout(words,gloss,harmony,flags&1,flags&2);
            assert(g.backingOffset==((flags&1)?gloss:0));
            assert(g.height-words-g.backingOffset==((flags&2)?harmony:0));
            assert(SGCueLayout(words,gloss,harmony,false,false).height==words);
        }
    }
    for (int i=0;i<=900;i+=3) {
        SGRLyricsLockRect panel={10,27,i,900-i};
        SGRLyricsLockLayout layout=SGRLyricsFloatingLock(panel);
        assert(layout.lines.y==27 && layout.lines.height==panel.height && layout.lines.width==panel.width);
        assert(layout.target.x+layout.target.width==10+i && layout.target.y==27);
        assert(layout.target.width<=44 && layout.target.height<=44 && layout.target.height<=panel.height);
        if (i>=44 && i<=856) assert(layout.target.width==44 && layout.target.height==44);
    }
    puts("PASS R16 swipe axis, thresholds, HEX, experiment isolation, A-B, floating lyrics control");
}
