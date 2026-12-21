// Offline, bounded-memory stereo measurements. Never called by the render callback.
#include "Audio.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    double b0,b1,b2,a1,a2,z1[2],z2[2];
} Section;

struct TYMeter {
    Section shelf, rolloff, treble[4];
    double power, high, peak, weighted, blocks[4];
    double sinc[3][16], history[2][16];
    uint64_t frames, clipping, step, chunk;
    uint64_t plateaus;
    int run[2];
    uint32_t used;
    uint32_t bins[901];
    bool spectrum;
};

static inline double process(Section *s,int ch,double x) {
    double y=x*s->b0+s->z1[ch];
    s->z1[ch]=s->b1*x-s->a1*y+s->z2[ch];
    s->z2[ch]=s->b2*x-s->a2*y;
    return y;
}

static Section highpass(double rate,double freq,double q,bool unity) {
    double k=tan(M_PI*freq/rate),a=1/(1+k/q+k*k),b=unity?1:a;
    return (Section){.b0=b,.b1=-2*b,.b2=b,.a1=2*(k*k-1)*a,.a2=(1-k/q+k*k)*a};
}

TYMeter *tyMeterCreate(double rate) {
    if (!(rate>=8000 && rate<=1536000)) return NULL;
    TYMeter *m=calloc(1,sizeof(*m));
    if (!m) return NULL;
    // BS.1770 stereo K-weighting at the native sample rate.
    double k=tan(M_PI*1681.974450955533/rate),q=0.7071752369554196;
    double a=1/(1+k/q+k*k),h=pow(10,3.999843853973347/20),b=pow(h,0.4996667741545416);
    m->shelf=(Section){.b0=(h+b*k/q+k*k)*a,.b1=2*(k*k-h)*a,.b2=(h-b*k/q+k*k)*a,
                       .a1=2*(k*k-1)*a,.a2=(1-k/q+k*k)*a};
    m->rolloff=highpass(rate,38.13547087602444,0.5003270373238773,true);
    m->step=llround(rate/10);
    m->spectrum=rate>=88200;
    for (int j=0;j<4 && m->spectrum;j++)
        m->treble[j]=highpass(rate,22500,0.5/cos(M_PI*(2*j+1)/16),false);
    // Three interpolated phases in addition to the sample peak.
    for (int ph=0;ph<3;ph++) {
        double sum=0;
        for (int j=0;j<16;j++) {
            double t=j-7-(ph+1)*.25;
            sum+=(m->sinc[ph][j]=sin(M_PI*t)/(M_PI*t)*(.5+.5*cos(M_PI*t/8)));
        }
        for (int j=0;j<16;j++) m->sinc[ph][j]/=sum;
    }
    return m;
}
static inline void peak(TYMeter *m,int ch,double x) {
    double *h=m->history[ch];
    memmove(h+1,h,15*sizeof(double)); h[0]=x;
    m->peak=fmax(m->peak,fabs(x));
    for (int ph=0;ph<3;ph++) {
        double v=0;
        for (int j=0;j<16;j++) v+=h[j]*m->sinc[ph][j];
        m->peak=fmax(m->peak,fabs(v));
    }
}
static void addBlock(TYMeter *m,double energy) {
    if (energy<=0) return;
    double lu=-.691+10*log10(energy);
    if (lu>=-70) ++m->bins[(int)fmin(900,round(10*lu)+700)];
}
bool tyMeterAdd(TYMeter *m,const float *pcm,const int32_t *integer,uint32_t count,int bits) {
    for (uint32_t i=0;i<count;i++) {
        for (int ch=0;ch<2;ch++) {
            double v=integer?integer[2*i+ch]/2147483648.0:pcm[2*i+ch];
            if (!isfinite(v) || fabs(v)>256) return false;
            if (integer) m->used|=(uint32_t)integer[2*i+ch];
            // Count same-polarity full-scale runs once, even across blocks.
            // A single peak at full scale is not evidence of a flat top.
            int side=v<=-1 ? -1 : v>=(integer ? 1-ldexp(1,1-bits) : 1) ? 1 : 0;
            if (side) ++m->clipping;
            int run=m->run[ch]*side;
            if (run==2) ++m->plateaus;
            m->run[ch]=side*(run<=0 ? 1 : run<3 ? run+1 : 3);
            m->power+=v*v;
            peak(m,ch,v);
            double weighted=process(&m->rolloff,ch,process(&m->shelf,ch,v));
            m->weighted+=weighted*weighted;
            if (m->spectrum) {
                for (int j=0;j<4;j++) v=process(m->treble+j,ch,v);
                m->high+=v*v;
            }
        }
        if (++m->frames%m->step==0) {
            m->blocks[m->chunk%4]=m->weighted;
            m->weighted=0;
            if (++m->chunk>=4)
                addBlock(m,(m->blocks[0]+m->blocks[1]+m->blocks[2]+m->blocks[3])/(4*m->step));
        }
    }
    return true;
}
TYReport tyMeterFinish(TYMeter *m) {
    for (int j=0;j<16;j++) {peak(m,0,0);peak(m,1,0);}
    if (m->chunk<4 && m->frames)
        addBlock(m,(m->blocks[0]+m->blocks[1]+m->blocks[2]+m->weighted)/m->frames);
    double rms=sqrt(m->power/fmax(1,m->frames*2));
    double peakDB=20*log10(fmax(1e-6,m->peak));
    return (TYReport){peakDB,peakDB-20*log10(fmax(1e-6,rms)),
        m->spectrum && rms>1e-6?10*log10(fmax(1e-14,m->high/m->power)):0,
        m->clipping,m->used?32-__builtin_ctz(m->used):0,m->bins,m->plateaus};
}
void tyMeterFree(TYMeter *m) {free(m);}
