#include <assert.h>
#include <stdio.h>
#include "Shared/LyricsSources/SGPersonalPolicy.h"
int main(void) {
    assert(SGSourceModeFor(false,false,false)==SGSourceAutomatic);
    assert(SGSourceModeFor(true,true,false)==SGSourceDisabled);
    assert(SGSourceModeFor(true,true,true)==SGSourceDisabled);
    assert(SGSourceModeFor(true,false,true)==SGSourcePersonal);
    assert(SGSourceModeFor(true,false,false)==SGSourceProvider);
    unsigned permutations=0;
    for (unsigned a=0;a<3;a++) for (unsigned b=0;b<3;b++) for (unsigned c=0;c<3;c++) {
        if (a==b || a==c || b==c) {
            for(unsigned i=0;i<3;i++) assert(SGTimingPriority(a,b,c,i)==i);
            continue;
        }
        permutations++;
        assert(SGTimingPriority(a,b,c,a)==0 && SGTimingPriority(a,b,c,b)==1 && SGTimingPriority(a,b,c,c)==2);
        for(unsigned x=0;x<3;x++) for(unsigned y=0;y<3;y++) {
            assert(!SGUseFresh(x,y,true,true));
            assert(SGUseFresh(x,y,true,false)==(x<y));
            assert(SGUseFresh(x,y,false,false));
        }
    }
    assert(permutations==6);
    puts("PASS R13 all timing orders, ties, invalid preferences, off and manual modes");
}
