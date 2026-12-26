#ifndef SGR_SHAKE_POLICY_H
#define SGR_SHAKE_POLICY_H
#include <stdbool.h>
static inline bool SGRShakeAllowed(bool enabled,bool foreground,bool editing,bool player,bool lyrics,long scope,long action) {
    if(!enabled || !foreground || editing || scope<0 || scope>2 || action<0 || action>7) return false;
    if((scope==0 && !player)||(scope==1 && !lyrics)) return false;
    if((action==5 && !player)||(action==6 && !lyrics))return false;
    return true;
}
static inline bool SGRShakeCoolingDown(double last,double now) {return last>0 && now-last<1.8;}
#endif
