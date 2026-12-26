#include "SGLocalZIP.hpp"
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <memory>
#include <set>
#include <zlib.h>
#include <fcntl.h>
#include <unistd.h>
namespace SGLocalZIP {
namespace {
struct CloseFile { void operator()(FILE *p)const { if(p)fclose(p); } };
using File=std::unique_ptr<FILE,CloseFile>;
File open(const std::string &path,const char *mode){
    if(std::strcmp(mode,"wbx")!=0)return File(fopen(path.c_str(),mode));
    int fd=::open(path.c_str(),O_WRONLY|O_CREAT|O_EXCL,0600);if(fd<0)return File();
    FILE *p=fdopen(fd,"wb");if(!p){close(fd);std::remove(path.c_str());}return File(p);
}
bool seek(FILE *p,uint64_t n){return n<=MaxBytes&&fseek(p,static_cast<long>(n),SEEK_SET)==0;}
uint64_t pos(FILE *p){long n=ftell(p);return n<0?UINT64_MAX:static_cast<uint64_t>(n);}
bool bytes(FILE *p,const void *data,size_t n){return fwrite(data,1,n,p)==n;}
bool read(FILE *p,void *data,size_t n){return fread(data,1,n,p)==n;}
bool w16(FILE *p,uint16_t n){unsigned char a[2]={(unsigned char)n,(unsigned char)(n>>8)};return bytes(p,a,2);}
bool w32(FILE *p,uint32_t n){return w16(p,n&65535)&&w16(p,n>>16);}
uint16_t r16(const unsigned char *a){return uint16_t(a[0])|(uint16_t(a[1])<<8);}
uint32_t r32(const unsigned char *a){return uint32_t(r16(a))|(uint32_t(r16(a+2))<<16);}
bool copy(FILE *in,FILE *out,uint32_t count,uint32_t &checksum){
    std::array<unsigned char,65536> block{};uLong crc=crc32(0L,Z_NULL,0);
    while(count){unsigned n=std::min<uint32_t>(count,block.size());if(!read(in,block.data(),n)||!bytes(out,block.data(),n))return false;crc=crc32(crc,block.data(),n);count-=n;}
    checksum=static_cast<uint32_t>(crc);return true;
}
bool local(FILE *p,const Entry &e){
    return w32(p,0x04034b50)&&w16(p,20)&&w16(p,0x800)&&w16(p,0)&&w16(p,0)&&w16(p,0x21)
      &&w32(p,e.crc)&&w32(p,e.size)&&w32(p,e.size)&&w16(p,e.name.size())&&w16(p,0)&&bytes(p,e.name.data(),e.name.size());
}
bool central(FILE *p,const Entry &e){
    return w32(p,0x02014b50)&&w16(p,20)&&w16(p,20)&&w16(p,0x800)&&w16(p,0)&&w16(p,0)&&w16(p,0x21)
      &&w32(p,e.crc)&&w32(p,e.size)&&w32(p,e.size)&&w16(p,e.name.size())&&w16(p,0)&&w16(p,0)
      &&w16(p,0)&&w16(p,0)&&w32(p,0)&&w32(p,e.offset)&&bytes(p,e.name.data(),e.name.size());
}
}
bool safeName(const std::string &name){
    if(name.empty()||name.size()>180||name.front()=='/'||name.back()=='/')return false;
    size_t start=0;
    for(size_t i=0;i<=name.size();i++){
        if(i==name.size()||name[i]=='/'){if(i==start||name[start]=='.')return false;start=i+1;continue;}
        char c=name[i];if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='.'||c=='_'||c=='-'))return false;
    }
    return true;
}
bool write(const std::string &temporaryZip,const std::vector<std::pair<std::string,std::string>> &members){
    if(members.empty()||members.size()>MaxEntries)return false;
    File output=open(temporaryZip,"wbx");if(!output)return false;
    auto failed=[&](){output.reset();std::remove(temporaryZip.c_str());return false;};
    std::vector<Entry> entries;std::set<std::string> seen;
    for(const auto &member:members){
        if(!safeName(member.first)||!seen.insert(member.first).second)return failed();
        File input=open(member.second,"rb");if(!input||fseek(input.get(),0,SEEK_END)!=0)return failed();
        uint64_t size=pos(input.get()),offset=pos(output.get());
        if(size>MaxEntry||offset>MaxBytes||size+offset+1024>MaxBytes||!seek(input.get(),0))return failed();
        Entry e{member.first,0,static_cast<uint32_t>(size),static_cast<uint32_t>(offset),0};
        if(!local(output.get(),e)||!copy(input.get(),output.get(),e.size,e.crc)||fgetc(input.get())!=EOF||ferror(input.get()))return failed();
        uint64_t end=pos(output.get());
        if(!seek(output.get(),e.offset)||!local(output.get(),e)||!seek(output.get(),end))return failed();
        entries.push_back(e);
    }
    uint64_t offset=pos(output.get());for(const auto &e:entries)if(!central(output.get(),e))return failed();
    uint64_t end=pos(output.get());
    if(end+22>MaxBytes||!w32(output.get(),0x06054b50)||!w16(output.get(),0)||!w16(output.get(),0)||!w16(output.get(),entries.size())||!w16(output.get(),entries.size())||!w32(output.get(),end-offset)||!w32(output.get(),offset)||!w16(output.get(),0)||fflush(output.get())!=0)return failed();
    if(fclose(output.release())!=0){std::remove(temporaryZip.c_str());return false;}return true;
}
bool inspect(const std::string &zip,std::vector<Entry> &entries){
    entries.clear();File input=open(zip,"rb");if(!input||fseek(input.get(),0,SEEK_END)!=0)return false;
    uint64_t end=pos(input.get());unsigned char tail[22];
    if(end<22||end>MaxBytes||!seek(input.get(),end-22)||!read(input.get(),tail,22)||r32(tail)!=0x06054b50||r16(tail+4)||r16(tail+6)||r16(tail+8)!=r16(tail+10)||r16(tail+20))return false;
    unsigned count=r16(tail+10);uint64_t offset=r32(tail+16),length=r32(tail+12);
    if(!count||count>MaxEntries||offset+length!=end-22||!seek(input.get(),offset))return false;
    std::vector<Entry> result;std::set<std::string> seen;
    for(unsigned i=0;i<count;i++){
        unsigned char c[46];
        if(!read(input.get(),c,46)||r32(c)!=0x02014b50||r16(c+8)!=0x800||r16(c+10)!=0||r32(c+20)!=r32(c+24)||r16(c+30)||r16(c+32)||r16(c+34)||r32(c+38)!=0)return false;
        uint16_t n=r16(c+28);if(!n||n>180)return false;
        std::string name(n,'\0');if(!read(input.get(),&name[0],n)||!safeName(name)||!seen.insert(name).second)return false;
        Entry e{name,r32(c+16),r32(c+24),r32(c+42),0};uint64_t resume=pos(input.get());
        if(e.size>MaxEntry||static_cast<uint64_t>(e.offset)+30+n+e.size>offset||!seek(input.get(),e.offset))return false;
        unsigned char l[30];std::string localName(n,'\0');
        if(!read(input.get(),l,30)||r32(l)!=0x04034b50||r16(l+6)!=0x800||r16(l+8)!=0||r32(l+14)!=e.crc||r32(l+18)!=e.size||r32(l+22)!=e.size||r16(l+26)!=n||r16(l+28)||!read(input.get(),&localName[0],n)||localName!=name)return false;
        e.data=static_cast<uint32_t>(pos(input.get()));if(!seek(input.get(),resume))return false;result.push_back(e);
    }
    if(pos(input.get())!=end-22)return false;
    std::vector<Entry> ordered=result;
    std::sort(ordered.begin(),ordered.end(),[](const Entry &a,const Entry &b){return a.offset<b.offset;});
    uint64_t next=0;for(const auto &e:ordered){if(e.offset!=next)return false;next=uint64_t(e.data)+e.size;}
    if(next!=offset)return false;
    entries=std::move(result);return true;
}
bool extract(const std::string &zip,const Entry &entry,const std::string &temporaryOutput){
    std::vector<Entry> entries;if(!inspect(zip,entries))return false;
    auto match=std::find_if(entries.begin(),entries.end(),[&](const Entry &e){return e.name==entry.name&&e.crc==entry.crc&&e.size==entry.size&&e.offset==entry.offset;});
    if(match==entries.end())return false;
    File input=open(zip,"rb");if(!input||!seek(input.get(),match->data))return false;
    File output=open(temporaryOutput,"wbx");if(!output)return false;
    uint32_t checksum=0;bool ok=copy(input.get(),output.get(),match->size,checksum)&&checksum==match->crc&&fflush(output.get())==0;
    if(fclose(output.release())!=0)ok=false;
    if(!ok)std::remove(temporaryOutput.c_str());
    return ok;
}
}
