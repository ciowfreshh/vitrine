#include "Shared/LocalFiles/SGLocalZIP.hpp"
#include <cassert>
#include <fstream>
#include <iostream>
using namespace SGLocalZIP;
int main(int argc,char **argv){
    assert(argc==2);std::string root=argv[1],media=root+"/audio",zip=root+"/music.zip";
    {std::ofstream f(media,std::ios::binary);for(int i=0;i<1024*1024;i++)f.put(char(i%251));}
    assert(safeName("audio/a.m4a")&&!safeName("../escape")&&!safeName("audio/../escape")&&!safeName("/root")&&!safeName("x\\y"));
    assert(!write(root+"/unsafe.zip",{{"../escape",media}}));assert(!write(root+"/duplicate.zip",{{"a",media},{"a",media}}));
    assert(write(zip,{{"audio/a.m4a",media},{"artwork/shared.mp4",media}}));assert(!write(zip,{{"audio/a.m4a",media}}));
    std::vector<Entry> entries;assert(inspect(zip,entries)&&entries.size()==2&&entries[0].size==1024*1024);
    assert(extract(zip,entries[0],root+"/unpacked"));assert(!extract(zip,entries[0],root+"/unpacked"));
    {std::fstream f(zip,std::ios::in|std::ios::out|std::ios::binary);f.seekp(entries[0].data);f.put('X');}
    assert(!extract(zip,entries[0],root+"/corrupt"));{std::ifstream f(root+"/corrupt");assert(!f.good());}
    std::cout<<"R11 ZIP: streamed roundtrip, traversal, duplicates, overwrite and CRC checks passed\n";
}
