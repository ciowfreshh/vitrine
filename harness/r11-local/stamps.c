#include <assert.h>
#include <stdio.h>
#include "Shared/LocalFiles/SGLRCStamp.h"
int main(void){
uint32_t v=0;assert(SGLRCHourStamp("00:00:01",8,&v)&&v==1);assert(SGLRCHourStamp("00:03:07",8,&v)&&v==187);assert(SGLRCHourStamp("01:00:00",8,&v)&&v==3600);
assert(!SGLRCHourStamp("00:60:01",8,&v));assert(!SGLRCHourStamp("00:00:60",8,&v));assert(!SGLRCHourStamp("00:03.07",8,&v));assert(!SGLRCHourStamp("00:01",5,&v));assert(!SGLRCHourStamp("16:40:00",8,&v));assert(!SGLRCHourStamp("aa:00:00",8,&v));puts("R11 timestamp parser: 9 checks passed");
}
