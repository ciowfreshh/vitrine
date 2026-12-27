#include "Shared/MusicTools/SGMusicPolicy.h"
#include "Shared/LocalFiles/SGLRCStamp.h"
#include "Shared/LocalFiles/SGLocalZIP.hpp"
#include "Shared/LyricsSources/SGPersonalPolicy.h"
#include <algorithm>
#include <cassert>
#include <fstream>
#include <iostream>
int main(int argc,char **argv) {
    assert(argc==2);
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
