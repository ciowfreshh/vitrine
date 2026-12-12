// Worker-only rational, bandlimited resampling between native 48 kHz and the 44.1 kHz model.
// No allocation or filter setup on the render thread. Reflect at window edges; zero phase delay.
#pragma once
#include <math.h>
#include <stdint.h>
#include <stdbool.h>
enum { SGSingResampleTaps = 48, SGSingResamplePhases = 160 };
typedef struct {
    unsigned step, phases;
    float coeff[SGSingResamplePhases][SGSingResampleTaps];
} SGSingResampler;
static inline bool SGSingResamplerInit(SGSingResampler *r, unsigned src, unsigned dst) {
    if (!((src == 48000 && dst == 44100) || (src == 44100 && dst == 48000))) return false;
    r->step = src / 300; r->phases = dst / 300;
    const double pi = 3.14159265358979323846;
    double cutoff = fmin(1., (double)dst/src) * .94;
    for (unsigned p=0; p<r->phases; ++p) {
        double sum=0;
        for (int t=0; t<SGSingResampleTaps; ++t) {
            double x=t-(SGSingResampleTaps/2-1)-(double)p/r->phases;
            double w=.42+.5*cos(pi*x/(SGSingResampleTaps/2))+.08*cos(2*pi*x/(SGSingResampleTaps/2));
            double c=w*(fabs(x)<1e-12?cutoff:sin(pi*cutoff*x)/(pi*x));
            r->coeff[p][t]=(float)c; sum+=c;
        }
        for (int t=0; t<SGSingResampleTaps; ++t) r->coeff[p][t]/=(float)sum;
    }
    return true;
}
static inline void SGSingResampleWindow(const SGSingResampler *r, const float *in, unsigned n, float *out, unsigned m) {
    for (unsigned i=0; i<m; ++i) {
        unsigned v=i*r->step, p=v%r->phases;
        int base=(int)(v/r->phases)-(SGSingResampleTaps/2-1);
        float sum=0;
        for (int t=0; t<SGSingResampleTaps; ++t) {
            int j=base+t;
            if (j<0) j=-j;
            if (j>=(int)n) j=2*(int)n-2-j;
            sum+=in[j]*r->coeff[p][t];
        }
        out[i]=sum;
    }
}
