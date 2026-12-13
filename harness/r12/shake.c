#include "Redesigned/Player/SGRShakePolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    for (int scope=0;scope<3;scope++) for (int action=0;action<8;action++) {
        assert(!SGRShakeAllowed(false,true,false,true,true,scope,action));
        assert(!SGRShakeAllowed(true,false,false,true,true,scope,action));
        assert(!SGRShakeAllowed(true,true,true,true,true,scope,action));
        assert(SGRShakeAllowed(true,true,false,true,true,scope,action));
    }
    assert(!SGRShakeAllowed(true,true,false,false,false,0,0));
    assert(!SGRShakeAllowed(true,true,false,true,false,1,0));
    assert(!SGRShakeAllowed(true,true,false,false,false,2,5));
    assert(!SGRShakeAllowed(true,true,false,true,false,2,6));
    assert(SGRShakeAllowed(true,true,false,false,false,2,0));
    assert(SGRShakeAllowed(true,true,false,false,false,2,7));
    assert(!SGRShakeAllowed(true,true,false,true,true,3,0));
    assert(!SGRShakeAllowed(true,true,false,true,true,1,8));
    assert(!SGRShakeCoolingDown(0,1));
    assert(SGRShakeCoolingDown(10,10.2));
    assert(!SGRShakeCoolingDown(10,12));
    puts("PASS R12 shake: foreground, switch, editing, scope, actions and cooldown");
}
