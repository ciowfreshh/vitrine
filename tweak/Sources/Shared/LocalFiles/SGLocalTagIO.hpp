#pragma once
#include <string>
#include <vector>
#include <cstdint>
namespace SGLocalTagIO {
struct Tags {
    std::string title, artist, album;
    std::vector<unsigned char> cover;
    int durationMs = 0, sampleRate = 0, channels = 0;
};
enum class CoverMode { Keep, Replace, Remove };
bool read(const char *path, Tags &out);
bool write(const char *path, const Tags &wanted, CoverMode artwork);
}
