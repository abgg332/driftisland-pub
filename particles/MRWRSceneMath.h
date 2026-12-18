#pragma once
#include "MRWRNightSky.h"
static const double MRWRSceneTau=6.283185307179586;
typedef struct { double x,y,scale,alpha,angle; } MRWRLightPose;
static inline double MRWRLightOffset(unsigned i) {
    uint32_t seed=(i+5)*0x9e3779b9u;
    return MRWRParticleRandom(&seed);
}
enum { MRWRWindowRain, MRWRSaturn, MRWRSceneCount };
static inline unsigned MRWRSceneCountForDensity(int kind,double d) {
    static const unsigned budget[]={19,18};
    return kind<0 || kind>=MRWRSceneCount || d<=0 ? 0 : MRWRSkyCount(budget[kind],d);
}
static inline MRWRLightPose MRWRScenePoint(int kind,unsigned i,double phase) {
    uint32_t seed=(i+13)*0x9e3779b9u;
    double x=MRWRParticleRandom(&seed),y=MRWRParticleRandom(&seed),z=MRWRParticleRandom(&seed);
    double p=phase*MRWRSceneTau;
    double a=.5+.5*sin(p*(1+i%2)+y*17.);
    MRWRLightPose q={x,y,.46+.83*z,.16+.84*a*a,0};
    if(kind==MRWRWindowRain) {
        q.x=x+.006*sin(2.*p+y*9.);
        q.y=1.16*(phase-.060*sin(2.*p))-.08;
        q.alpha=.96*MRWRSkyEase(phase*12.)*MRWRSkyEase((1.-phase)*12.);
        q.scale=.4+.76*z;
    } else {
        if(i%3==0) return q;
        double d=174+156.*y,u=d*cos(p),v=.277*d*sin(p);
        q.x=(913.+u*cos(-.326)-v*sin(-.326))/1212.;
        q.y=(171.+u*sin(-.326)+v*cos(-.326))/586.;
        if(v<0.)q.alpha*=MRWRSkyEase((hypot(u,v)-111.)/15.);
    }
    return q;
}
static inline double MRWRScenePeriod(int kind,unsigned i) {
    if(kind==MRWRWindowRain)return 4.+(i%6);
    if(kind==MRWRSaturn && i%3!=0)return i%2?8.:4.;
    return 5.+(i%5);
}
static inline double MRWRSceneDiameter(int kind) {
    const double sizes[]={.029,.041};
    return sizes[kind];
}
