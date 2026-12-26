#pragma once
#include <stdbool.h>
#include <stddef.h>
enum SGSourceMode { SGSourceAutomatic, SGSourceDisabled, SGSourcePersonal, SGSourceProvider };
static inline enum SGSourceMode SGSourceModeFor(bool hasKey, bool off, bool personal) {
    if (!hasKey) return SGSourceAutomatic;
    if (off) return SGSourceDisabled;
    return personal ? SGSourcePersonal : SGSourceProvider;
}
static inline unsigned SGTimingPriority(unsigned a, unsigned b, unsigned c, unsigned type) {
    if (a>2 || b>2 || c>2 || a==b || a==c || b==c) return type;
    return type==a ? 0 : type==b ? 1 : 2;
}
static inline bool SGUseFresh(unsigned rank, unsigned oldRank, bool oldContent, bool locked) {
    return !locked && (!oldContent || rank < oldRank);
}
