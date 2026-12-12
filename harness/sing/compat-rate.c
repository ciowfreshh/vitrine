// Portable verification of the worker's rate conversion; no CoreML or audio device needed.
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
#include "SGSingResample.h"
int main(void) {
    const unsigned native=96000, model=88200;
    float *a=calloc(native,sizeof *a), *b=calloc(model,sizeof *b), *c=calloc(native,sizeof *c);
    assert(a && b && c);
    SGSingResampler down,up;
    assert(SGSingResamplerInit(&down,48000,44100));
    assert(SGSingResamplerInit(&up,44100,48000));
    for(unsigned i=0;i<native;i++) a[i]=0.5f;
    SGSingResampleWindow(&down,a,native,b,model);
    SGSingResampleWindow(&up,b,model,c,native);
    double dc=0; for(unsigned i=0;i<native;i++) dc=fmax(dc,fabs(c[i]-a[i]));
    assert(dc<1e-5);
    const double pi=3.14159265358979323846;
    for(unsigned i=0;i<native;i++) a[i]=.7*sin(2*pi*440*i/48000)+.2*cos(2*pi*997*i/48000);
    SGSingResampleWindow(&down,a,native,b,model);
    SGSingResampleWindow(&up,b,model,c,native);
    double error=0, energy=0;
    for(unsigned i=64;i<native-64;i++){assert(isfinite(c[i]));error+=(a[i]-c[i])*(a[i]-c[i]);energy+=a[i]*a[i];}
    double snr=10*log10(energy/error);
    assert(snr>65);
    for(unsigned i=0;i<native;i++) a[i]=sin(2*pi*23500*i/48000);
    SGSingResampleWindow(&down,a,native,b,model);
    double aliased=0; for(unsigned i=64;i<model-64;i++) aliased+=b[i]*b[i];
    double rms=sqrt(aliased/(model-128)); assert(rms<0.02);
    printf("PASS 48000 -> 44100 -> 48000; DC error %.8f, round-trip SNR %.1f dB, high-band residual %.6f RMS\n",dc,snr,rms);
    free(a);free(b);free(c);return 0;
}
