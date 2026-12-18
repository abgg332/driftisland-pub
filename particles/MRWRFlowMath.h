#pragma once
#include "MRWRSceneMath.h"

// All positions are fractions of the canvas. Track zero moves
// the full image. The remaining tracks carry broad, feathered color fields.
typedef struct {
    double x,y,width,height,period;
} MRWRPastelLight;
static const MRWRPastelLight MRWRPastelLights[]={
    {.50,.50,1.00,1.00,24.},
    {.23,.53,1.28,.86,17.},
    {.78,.68,1.41,.89,23.},
    {.43,.24,1.74,.94,19.},
    {.51,.91,1.65,.81,27.},
    {.76,.35,1.20,.75,21.},
    {.40,.67,1.08,.74,26.}
};
enum { MRWRPastel, MRWRDawn, MRWRDusk, MRWRPastelSchemeCount };
typedef struct {
    uint32_t lights[6],shade;
    double caption,controls;
} MRWRPastelPalette;
// The first four lights are visible at normal density. Include both gradient
// endpoints there, with softer midtones for the surrounding motion.
static const MRWRPastelPalette MRWRPastelPalettes[]={
    {{0xff89b9,0x89d6f3,0xffdc49,0xffcade,0xffad88,0xd1b2e9},0x37203d,.15,.095},
    {{0x6fe8b6,0xffff7e,0x00a8c5,0x10b5c6,0xe1fe8d,0x28c4c5},0x053e53,.25,.22}, // 37
    {{0xca3e9b,0xee617c,0x7514b3,0x9220af,0xe75589,0x841ab1},0x2d0f43,.16,.12}  // 26
};
static inline unsigned MRWRPastelCount(double density) {
    // Four soft lights at 100%, six at 150%, one in deep power saving.
    return MRWRSkyCount(4,density);
}
static inline MRWRLightPose MRWRPastelPose(unsigned layer,double phase,double size) {
    double t=MRWRSceneTau*phase;
    if(!layer) {
        // The margin on each side grows faster than the translation. The
        // unscaled image is visible at the start and middle of every loop.
        double s=sin(t),k=s*s;
        MRWRLightPose p={.5+.023*k*sin(2*t),.5+.045*k*s,1.+.106*k,1.,0.};
        return p;
    }
    MRWRPastelLight field=MRWRPastelLights[layer];
    double a=t+(layer-1)*2.4;
    MRWRLightPose p={field.x+.18*sin(a),field.y+.108*sin(2.*t+layer*1.7),
                     (.4+.6*size)*(1.+.13*cos(a)),.36+.16*sin(a+.45),0.};
    return p;
}
static inline unsigned MRWRGoldSparks(double density) {
    return MRWRSkyCount(19,density);
}
static inline double MRWRFlowDimming(double x,double y) {
    // Reduce travelling highlights in the central area, without putting
    // a second dark plate over the thumbnail's existing shading.
    double dx=(x-.383)/.183,dy=(y-.256)/.112,bar=(y-.807)/.103;
    return (1.-.83*exp(-dx*dx-dy*dy))*(1.-.52*exp(-bar*bar));
}
static inline MRWRLightPose MRWRGoldSpark(unsigned i,double f) {
    uint32_t seed=(i+37u)*0x9e3779b9u;
    double a=MRWRParticleRandom(&seed);
    MRWRParticleRandom(&seed); // Preserve the original sequence for spark size.
    double c=MRWRParticleRandom(&seed),p=MRWRSceneTau*f;
    MRWRLightPose q={1.18*a-.09+.195*(.5-f),1.15*f-.075,.42+.61*c,.3+.68*pow(.5+.5*sin(3*p+a*13.),2.),0.};
    q.alpha*=MRWRSkyEase(6.*f)*MRWRSkyEase(6.*(1.-f));
    q.alpha*=MRWRFlowDimming(q.x,q.y);
    q.scale*=.76+.36*q.alpha;
    return q;
}
// A trail's head is its anchor. Tail and head use the same transform, so
// they stay aligned on wide and narrow phones, even at 2x playback speed.
typedef struct { double x,y,length,power,period; } MRWRGoldTrack;
static const MRWRGoldTrack MRWRGoldTracks[]={
    {861,184,285,1.35,3.6},{297,391,305,1.12,4.3},{1110,435,318,1.36,3.9},
    {618,239,213,.78,5.6},{77,458,235,1.1,4.6},{945,286,325,1.22,4.9},
    {473,567,236,1.2,5.3},{760,413,281,1.06,4.2},{165,284,207,.76,6.1},
    {390,73,178,.66,5.4},{1130,110,170,.74,4.7},{560,391,142,.71,5.8},
    {970,551,146,.8,3.8},{166,179,153,.71,4.4}
};
static inline unsigned MRWRGoldCount(double density) {
    unsigned n=MRWRSkyCount(9,density);
    unsigned cap=(unsigned)(sizeof MRWRGoldTracks/sizeof *MRWRGoldTracks);
    return n<cap?n:cap;
}
static inline double MRWRGoldOffset(MRWRGoldTrack t) { return (t.y+40.)/980.; }
static inline MRWRLightPose MRWRGoldPoint(MRWRGoldTrack track,double phase) {
    double y=-40.+980.*phase, x=track.x+.692*(track.y-y);
    MRWRLightPose q={x/1222.,y/590.,1.,MRWRSkyEase(phase*13.)*MRWRSkyEase((1.-phase)*6.),0};
    q.alpha*=MRWRFlowDimming(q.x,q.y);
    return q;
}
enum { MRWRGoldWidth=352,MRWRGoldHeight=52,MRWRGoldAnchor=24 };
static inline void MRWRGoldPixels(int tone,uint8_t *out) {
    // Molten gold: the four colour stops of preset 17. Premultiplied sRGB.
    const double colors[][3]={{1.,243./255.,160./255.},{1.,179./255.,0.},
        {1.,106./255.,0.},{1.,61./255.,110./255.}};
    for(int i=0;i<MRWRGoldWidth;i++) {
        double x=i-MRWRGoldAnchor, t=MRWRSkyClamp(x/304.);
        double hue=fmin(2.999,tone*.42+t*.52);
        int j=(int)hue;
        double p=hue-j,g=colors[j][1]*(1.-p)+colors[j+1][1]*p,b=colors[j][2]*(1.-p)+colors[j+1][2]*p;
        double fade=x<0?0.:(1.-t)*(1.-t);
        for(int k=0;k<MRWRGoldHeight;k++) {
            double y=k+.5-MRWRGoldHeight*.5,rr=x*x+y*y;
            double core=1.7*exp(-rr/9.)+.53*exp(-fabs(y)*1.48-fabs(x)*.12)+.4*exp(-fabs(x)*1.6-fabs(y)*.18);
            double plume=.84*exp(-rr/84.)+.17*exp(-rr/233.)+fade*(1.8*exp(-y*y/1.9)+.46*exp(-y*y/30.));
            double ray=fade*.45*exp(-y*y/1.25);
            MRWRSetLight(out+4*(k*MRWRGoldWidth+i),core+plume,core+plume*g+ray*.22,core+plume*b+ray*.65);
        }
    }
}
