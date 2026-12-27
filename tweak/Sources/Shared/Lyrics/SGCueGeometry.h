#pragma once
#include <stdbool.h>
#include <stddef.h>

// SGKaraokeCueTops returns one start per line and the end of the whole stack.
// Only the untrimmed result has the extra element. A stale measurement must
// never overwrite the one for the current track, width or translation style.
static inline bool SGAcceptCueMeasurement(size_t requested, size_t current,
                                          size_t lines, size_t positions) {
    return requested == current && lines > 0 && positions > 0 && positions - 1 == lines;
}

// Recompute from measured heights on each seek. A cue order change must not
// carry any rounding error (or a previous song's expanded row) into the stack.
typedef struct { double height, backingOffset; } SGCueGeometry;
static inline SGCueGeometry SGCueLayout(double base, double translation, double backing,
                                         bool translated, bool harmonizing) {
    double shift = translated ? translation : 0;
    SGCueGeometry geometry = {base + shift + (harmonizing ? backing : 0), shift};
    return geometry;
}
