#include "Redesigned/Player/SGRLyricsLockPolicy.h"
#include "Redesigned/Playlist/SGRSwipePolicy.h"
#include "Shared/MusicTools/SGMusicPolicy.h"
#include "Shared/LocalFiles/SGLRCStamp.h"
#include "Shared/LocalFiles/SGLocalZIP.hpp"
#include "Shared/LyricsSources/SGPersonalPolicy.h"
#include "Shared/Lyrics/SGCueGeometry.h"
#include <algorithm>
#include <cassert>
#include <fstream>
#include <iostream>
int main(int argc,char **argv) {
    assert(argc==2);

    // The last position is the stack end. Test both the initial layout and
    // its replacement when a translation arrives before it has been shown.
    assert(!SGAcceptCueMeasurement(1, 1, 0, 0));
    assert(!SGAcceptCueMeasurement(1, 1, 0, 1));
    for (size_t n : {1u, 2u, 10u, 63u, 512u, 4096u}) {
        assert(SGAcceptCueMeasurement(1, 1, n, n + 1));
        assert(!SGAcceptCueMeasurement(1, 1, n, n));
        assert(!SGAcceptCueMeasurement(1, 1, n, n + 2));
        assert(!SGAcceptCueMeasurement(1, 2, n, n + 1));
        assert(SGAcceptCueMeasurement(2, 2, n, n + 1));
    }
    puts("PASS lyric positions including stack end, empty and stale measurements");

 for(int w=0; w<=1200;w+=4)for(int h=0;h<=1200;h+=4){
  SGRLyricsLockRect rect{15,7,(double)w,(double)h};
  auto d=SGRLyricsFloatingLock(rect);
  assert(d.lines.width==w&&d.lines.height==h);
  assert(d.target.x>=15&&d.target.y>=7&&d.target.width<=44&&d.target.height<=44);
  assert(d.target.x+d.target.width<=15+w&&d.target.y+d.target.height<=7+h);
 }
 for(int m=-3;m<5;m++){
  auto mode=SGRLyricsControlModeFrom(m);
  for(int i=0;i<2;i++){
   assert(!SGRLyricsControlsShouldHide(mode,i,true));
   auto next=SGRLyricsControlsToggle(mode,i);
   assert(!SGRLyricsControlsUseAutomatic(next));
   assert(SGRLyricsControlsShouldHide(next,i,false)!=SGRLyricsControlsShouldHide(mode,i,false));
  }
 }
 for(int w=200;w<=1200;w+=5){
  double amt=SGRSwipeDistance(w);
  assert(!SGRSwipeLevel(w,amt-1,true));
  assert(SGRSwipeLevel(w,-amt,true)==1);
  assert(SGRSwipeLevel(w,amt*2,true)==2);
  assert(SGRSwipeLevel(w,-amt*2,false)==1);
 }
 assert(SGRSwipeRGB("#FF0099")==0xFF0099&&SGRSwipeRGB("X")==-1&&SGRSwipeRGB(nullptr)==-1);
 assert(!SGRSwipeHorizontal(5,0)&&!SGRSwipeHorizontal(7,9)&&SGRSwipeHorizontal(-28,6));
 assert(!SGMusicShouldLoop(2500,-1,2400,2600,true));
 assert(!SGMusicShouldLoop(2500,1200,2400,2399,true));
 assert(SGMusicShouldLoop(2500,1200,2400,2600,true));
 puts("PASS lock hit-testing, VoiceOver override, gestures, horizontal swipes, A-B edge cases");

    std::string prefix=std::string(argv[1])+"/";
    assert(!SGMusicInterval(-1, 0, 5000));
    assert(!SGMusicInterval(200, 1199, 5000));
    assert(!SGMusicInterval(200, 5001, 5000));
    assert(SGMusicInterval(200, 1200, 5000));
    assert(!SGMusicShouldLoop(1200,200,1200,5000,false));
    assert(SGMusicShouldLoop(1200,200,1200,5000,true));
    assert(SGTimingPriority(2,0,1,2)==0);
    uint32_t sec=0;
    assert(SGLRCHourStamp("01:02:03",8,&sec) && sec==3723);
    assert(!SGLRCHourStamp("00:60:01",8,&sec));
    assert(!SGLRCHourStamp("xx:00:01",8,&sec));
    assert(SGSourceModeFor(false,false,false)==SGSourceAutomatic);
    assert(SGSourceModeFor(true,true,false)==SGSourceDisabled);
    assert(SGSourceModeFor(true,false,true)==SGSourcePersonal);
    assert(SGSourceModeFor(true,false,false)==SGSourceProvider);
    assert(SGTimingPriority(0,1,2,1)==1);
    assert(!SGUseFresh(0,2,true,true));
    std::ofstream(prefix+"input") << "test record (synthetic)";
    assert(!SGLocalZIP::safeName("../outside"));
    assert(!SGLocalZIP::safeName("/absolute"));
    assert(!SGLocalZIP::safeName("dir/../../escape"));
    assert(SGLocalZIP::write(prefix+"archive.zip",{{"lyrics.txt",prefix+"input"}}));
    std::vector<SGLocalZIP::Entry> entries;
    assert(SGLocalZIP::inspect(prefix+"archive.zip",entries));
    assert(entries.size()==1 && entries[0].name=="lyrics.txt");
    assert(SGLocalZIP::extract(prefix+"archive.zip",entries[0],prefix+"output"));
    std::ifstream out(prefix+"output"); std::string line; std::getline(out,line);
    assert(line=="test record (synthetic)");
    // CRC mismatch must fail even when archive structure is valid.
    std::fstream damaged(prefix+"archive.zip",std::ios::in|std::ios::out|std::ios::binary);
    damaged.seekp(entries[0].data); damaged.put('X'); damaged.close();
    assert(!SGLocalZIP::extract(prefix+"archive.zip",entries[0],prefix+"corrupt"));
    std::cout<<"PASS portable: LRC timestamps, source modes, timing, ZIP roundtrip, traversal, CRC rejection\n";
}
