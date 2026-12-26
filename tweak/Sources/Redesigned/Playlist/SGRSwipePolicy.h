#pragma once
#include <stdbool.h>
#include <math.h>
static inline int SGRSwipeRGB(const char *s) {
    if (!s) return -1;
    if (*s == '#') ++s;
    int value=0;
    for (int i=0;i<6;++i) {
        int c=s[i];
        if (c>='0' && c<='9') c-='0';
        else if (c>='A' && c<='F') c=c-'A'+10;
        else if (c>='a' && c<='f') c=c-'a'+10;
        else return -1;
        value=value*16+c;
    }
    return s[6] ? -1 : value;
}
static inline bool SGRSwipeHorizontal(double x, double y) {
    return isfinite(x) && isfinite(y) && fabs(x)>fabs(y)*1.55 && fabs(x)>5;
}
static inline double SGRSwipeDistance(double width) {
    return fmax(54, fmin(96,width*.20));
}
static inline unsigned SGRSwipeLevel(double width,double x, bool second) {
    double distance=SGRSwipeDistance(width);
    return fabs(x)<distance ? 0 : second && fabs(x)>=distance*2 ? 2 : 1;
}
