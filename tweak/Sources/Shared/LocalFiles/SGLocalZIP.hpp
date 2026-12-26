#pragma once
#include <cstdint>
#include <string>
#include <utility>
#include <vector>
namespace SGLocalZIP {
constexpr uint64_t MaxBytes=2147483647ULL;
constexpr uint32_t MaxEntry=500U*1024U*1024U;
constexpr unsigned MaxEntries=4096;
struct Entry { std::string name; uint32_t crc=0,size=0,offset=0,data=0; };
bool safeName(const std::string &name);
bool write(const std::string &temporaryZip,const std::vector<std::pair<std::string,std::string>> &members);
bool inspect(const std::string &zip,std::vector<Entry> &entries);
bool extract(const std::string &zip,const Entry &entry,const std::string &temporaryOutput);
}
