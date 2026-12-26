#ifndef SG_LRC_STAMP_H
#define SG_LRC_STAMP_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
static inline bool SGLRCHourStamp(const char *p,size_t n,uint32_t *seconds) {
    if(!p||!seconds||n!=8||p[2]!=':'||p[5]!=':')return false;
    for(size_t i=0;i<n;i++)if(i!=2&&i!=5&&(p[i]<'0'||p[i]>'9'))return false;
    unsigned h=(p[0]-'0')*10+(p[1]-'0'),m=(p[3]-'0')*10+(p[4]-'0'),s=(p[6]-'0')*10+(p[7]-'0');
    if(m>=60||s>=60||h*60+m>999)return false;
    *seconds=(h*60+m)*60+s;return true;
}
#endif
