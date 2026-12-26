#pragma once
#include <stdbool.h>

// Recompute from measured heights on each seek. A cue order change must not
// carry any rounding error (or a previous song's expanded row) into the stack.
typedef struct { double height, backingOffset; } SGCueGeometry;
static inline SGCueGeometry SGCueLayout(double base, double translation, double backing,
                                         bool translated, bool harmonizing) {
    double shift = translated ? translation : 0;
    SGCueGeometry geometry = {base + shift + (harmonizing ? backing : 0), shift};
    return geometry;
}
