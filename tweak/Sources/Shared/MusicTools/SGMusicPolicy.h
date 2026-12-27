#pragma once
#include <stdbool.h>
#include <stdint.h>
static inline bool SGMusicInterval(int64_t start, int64_t end, int64_t duration) {
    return start >= 0 && end >= start && end-start >= 1000 && duration >= end;
}
static inline bool SGMusicShouldLoop(int64_t position, int64_t a, int64_t b, int64_t length, bool running) {
    return running && SGMusicInterval(a,b,length) && position >= b;
}
static inline bool SGMusicFeature(uint64_t flags, unsigned index) {
    return index < 64 && ((flags >> index)&1u) != 0;
}
