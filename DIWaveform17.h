/* iOS17 system waveform adapter. Hook ABI confirmed against reference runtime
   0x50fc (float samples*, NSUInteger count, float sampleRate, id settings),
   0x51c8 (NSArray amplitudes). Normalization/remap below is an adaptation,
   NOT a byte-for-byte reconstruction of reference 0x5440 or 0x2f3cc. */
#import <os/lock.h>
#include <math.h>
static os_unfair_lock diW17Lock=OS_UNFAIR_LOCK_INIT;
static float diW17Peak[64],diW17Previous=0;
static int diW17Tokens[8],diW17Meta=-1,diW17Demand=-1;
static uint64_t diW17Sequence=0,diW17ReadSeq=0;
static CFTimeInterval diW17Published=0,diW17ReadAt=0;
static BOOL diW17Ready=NO;
static float diW17Energy=0;
static BOOL diW17InitChannel(void){
 static dispatch_once_t once;
 dispatch_once(&once,^{
  BOOL ok=YES;
  for(int i=0;i<8;i++){NSString *n=[NSString stringWithFormat:@"com.abgg332.driftisland.wave17.b%d",i];if(notify_register_check(n.UTF8String,&diW17Tokens[i])!=NOTIFY_STATUS_OK)ok=NO;}
  if(notify_register_check("com.abgg332.driftisland.wave17.meta",&diW17Meta)!=NOTIFY_STATUS_OK)ok=NO;
  if(notify_register_check("com.abgg332.driftisland.wave17.demand",&diW17Demand)!=NOTIFY_STATUS_OK)ok=NO;
  diW17Ready=ok;
 });return diW17Ready;
}
/* ===== 3.1.58: 从 16 系统 DIReferenceSpectrum.h 移植的动态范围增强 =====
   iOS16 下 gDIReferenceRaw 走 512FFT + AGC(0.985/0.015) + pow(v/denom,1.35)
   + 0.72main/0.20secondary/0.08nearby 重映射, 72 段摆动在 0.2~1.0,
   于是 diFxAdvanceBeat 的 excess=E-(base*1.08+0.025) 能顶出瞬态 -> 缩放/粒子跟随。
   iOS17 的 wave17 原来只做线性 pk/peak, 动态被压平, energy 恒定 0.82 -> excess=0
   -> 效果"不跟随"。这里把 16 系统的 pow 拉伸 + 频谱重映射补回来, 让两条路同源同感。 */
static void diW17Shape16(float bands[64]){
    float norm[64];
    // pow 1.35 拉伸: 压低的中段被进一步压低, 突出的瞬态保持高位 -> 拉开动态
    for(int b=0;b<64;b++){
        float v=bands[b]; if(v<0)v=0; if(v>1)v=1;
        norm[b]=powf(v,1.35f);
    }
    // 0.72 main + 0.20 secondary + 0.08 nearby 重映射(与 16 系统 shaped 同构)
    for(int b=0;b<64;b++){
        float t=b/63.0f;
        int j=(int)floorf(t*63.0f); if(j>63)j=63;
        float main=norm[j];
        int k=(int)(fmodf(0.11f+0.47f*t,0.52f)*63.0f); if(k<0)k=0; if(k>63)k=63;
        float secondary=norm[k];
        float nearby=norm[j>0?j-1:0]; if(j<63) nearby=fmaxf(nearby,norm[j+1]);
        float shaped=0.72f*main+0.20f*secondary+0.08f*nearby;
        bands[b]=fminf(1.0f,fmaxf(secondary*0.16f,shaped));
    }
}
static void diW17Publish(const float *samples,NSUInteger count){
 if(!samples || count<2 || !diW17InitChannel())return;
 uint64_t demand=0;notify_get_state(diW17Demand,&demand);
 uint64_t nowMS=(uint64_t)(CACurrentMediaTime()*1000);
 if(!demand || nowMS<demand || nowMS-demand>1500)return;
 os_unfair_lock_lock(&diW17Lock);
 CFTimeInterval now=CACurrentMediaTime();
 if(now-diW17Published<1.0/60){os_unfair_lock_unlock(&diW17Lock);return;}
 diW17Published=now;count=MIN(count,(NSUInteger)512);
 float bands[64]={},sum=0;
 for(int b=0;b<64;b++){
  NSUInteger lo=b*count/64,hi=MAX(lo+1,(b+1)*count/64);hi=MIN(hi,count);
  float pk=0;
  for(NSUInteger j=lo;j<hi;j++){float v=samples[j];if(isfinite(v))pk=fmaxf(pk,fabsf(v));}
  diW17Peak[b]=fmaxf(pk,diW17Peak[b]*0.985f);
  bands[b]=fminf(1,pk/fmaxf(.001f,diW17Peak[b]));
 }
 /* 3.1.59: 独立能量改 FM sourceBeatEnergy 语义 —— 峰值, 不是均值。
    FM Runtime 写端(0x5848 fmax 累积)对独立能量取"全带最大带幅度", 对瞬态极敏感;
    旧版 e=sum/64 把 64 段平均, 瞬态抹平 → E 钉 0.6~0.8, beat 包络里
    excess=E-(base*1.08+0.025) 恒 0, drive 只剩 (E-0.58)*0.55≈0.03,
    pulse≈0.03 → 缩放 1.003 / 粒子弹跳≈0 —— 514 日志实证(驱=0.04 律缩=1.002 脉=0.05)。
    这里在 shape(0.72/0.20/0.08 混合)之前, 取低频 16 段(≈60~300Hz 底鼓区)的 AGC
    归一值 max: 底鼓起音直接顶满 1.0, 间歇回落到 0.2~0.4, 摆动量与 16 系统同源。 */
 float emax=0;
 for(int b=0;b<16;b++){if(bands[b]>emax)emax=bands[b];}
 diW17Shape16(bands); // 3.1.58: 16 系统同款动态增强
 for(int b=0;b<64;b++) sum+=bands[b];
 (void)sum;
 diW17Previous+=(emax-diW17Previous)*(emax>diW17Previous?.72f:.20f);
 for(int b=0;b<8;b++){
  uint64_t value=0;for(int j=0;j<8;j++)value|=(uint64_t)lrintf(bands[b*8+j]*255)<<(8*j);
  notify_set_state(diW17Tokens[b],value);
 }
 uint64_t meta=(++diW17Sequence & 0x00ffffffffffffffULL)|((uint64_t)lrintf(diW17Previous*255)<<56);
 notify_set_state(diW17Meta,meta);
 os_unfair_lock_unlock(&diW17Lock);
}
static id (*diW17InitOrig)(id,SEL,const float *,NSUInteger,float,id)=NULL;
static void (*diW17AmpOrig)(id,SEL,id)=NULL;
static id diW17Init(id self,SEL cmd,const float *data,NSUInteger count,float rate,id settings){
 diW17Publish(data,count);return diW17InitOrig(self,cmd,data,count,rate,settings);
}
static void diW17Amplitudes(id self,SEL cmd,id values){
 diW17AmpOrig(self,cmd,values);
 if(![values isKindOfClass:NSArray.class])return;
 float buffer[512];NSUInteger n=MIN((NSUInteger)512,[values count]);
 for(NSUInteger i=0;i<n;i++){id v=values[i];buffer[i]=[v respondsToSelector:@selector(floatValue)]?[v floatValue]:0;}
 diW17Publish(buffer,n);
}
static BOOL diW17Arg(Method m,unsigned i,const char *expected){
 char *t=method_copyArgumentType(m,i);BOOL ok=t && strcmp(t,expected)==0;if(t)free(t);return ok;
}
static void diW17Install(void){
 if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<17)return;
 Class cls=NSClassFromString(@"MRUWaveformData");if(!cls)return;
 static BOOL initDone=NO,ampDone=NO;
 SEL init=NSSelectorFromString(@"initWithFFTSamples:count:sampleRate:settings:");Method m=class_getInstanceMethod(cls,init);
 if(!initDone && m && method_getNumberOfArguments(m)==6 && diW17Arg(m,2,"^f") && diW17Arg(m,3,"Q") && diW17Arg(m,4,"f") && diW17Arg(m,5,"@")){
  MSHookMessageEx(cls,init,(IMP)diW17Init,(IMP *)&diW17InitOrig);initDone=YES;
 }
 SEL amp=NSSelectorFromString(@"setAmplitudes:");m=class_getInstanceMethod(cls,amp);
 if(!ampDone && m && method_getNumberOfArguments(m)==3 && diW17Arg(m,2,"@")){
  MSHookMessageEx(cls,amp,(IMP)diW17Amplitudes,(IMP *)&diW17AmpOrig);ampDone=YES;
 }
}
static BOOL diW17Read(float *out,float *energy){
 if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<17 || !diW17InitChannel())return NO;
 CFTimeInterval now=CACurrentMediaTime();
 notify_set_state(diW17Demand,(uint64_t)(now*1000));diW17Install();
 uint64_t a=0,b=0;notify_get_state(diW17Meta,&a);uint64_t seq=a&0x00ffffffffffffffULL;
 if(!seq)return NO;
 float raw[64];
 for(int i=0;i<8;i++){uint64_t v=0;notify_get_state(diW17Tokens[i],&v);for(int j=0;j<8;j++)raw[i*8+j]=((v>>(j*8))&255)/255.0f;}
 notify_get_state(diW17Meta,&b);if(a!=b)return NO;
 if(seq!=diW17ReadSeq){diW17ReadSeq=seq;diW17ReadAt=now;}
 if(now-diW17ReadAt>3.0)return NO; // iOS17: widen waveform timeout, avoid PCM fallback
 for(int i=0;i<72;i++){
  float pos=i*63.0f/71;int lo=(int)pos,hi=MIN(63,lo+1);float t=pos-lo;
  out[i]=raw[lo]*(1-t)+raw[hi]*t;
 }
 *energy=(a>>56)/255.0f;return YES;
}
__attribute__((constructor)) static void diW17Start(void){
 if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<17)return;
 dispatch_async(dispatch_get_main_queue(),^{diW17Install();
  const int retries[]={2,5,15,30,60}; for(int sec:retries)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)sec*NSEC_PER_SEC),dispatch_get_main_queue(),^{diW17Install();});
 });
}
