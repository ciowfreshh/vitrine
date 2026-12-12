#include "SGLocalTagIO.hpp"
#include <fstream>
#include <iostream>
#include <iterator>
#include <cassert>
int main(int argc,char **argv) {
    if(argc!=3) return 2;
    SGLocalTagIO::Tags t;
    assert(SGLocalTagIO::read(argv[1], t));
    auto before=t;
    t.title="Tên mới – SYNA"; t.artist="Nghệ sĩ"; t.album="Album thử";
    std::ifstream jpg(argv[2],std::ios::binary);
    t.cover.assign(std::istreambuf_iterator<char>(jpg),std::istreambuf_iterator<char>());
    assert(t.cover.size()>0);
    assert(SGLocalTagIO::write(argv[1],t,SGLocalTagIO::CoverMode::Replace));
    assert(SGLocalTagIO::read(argv[1],t)); assert(t.title=="Tên mới – SYNA" && t.artist=="Nghệ sĩ" && t.album=="Album thử");
    assert(t.durationMs==before.durationMs && t.sampleRate==before.sampleRate && t.channels==before.channels);
    assert(SGLocalTagIO::write(argv[1],t,SGLocalTagIO::CoverMode::Keep));
    assert(SGLocalTagIO::write(argv[1],t,SGLocalTagIO::CoverMode::Remove));
    assert(SGLocalTagIO::read(argv[1],t) && t.cover.empty());
    std::cout<<"PASS "<<argv[1]<<" metadata edit, cover replace/keep/remove\n";
}
