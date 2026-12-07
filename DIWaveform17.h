/* iOS17 system waveform adapter. Hook ABI confirmed against reference runtime
   0x50fc (float samples*, NSUInteger count, float sampleRate, id settings),
   0x51c8 (NSArray amplitudes).
   ===== 3.1.61: 修 3.1.60 致命数据源断裂 + FM 严格能量语义 =====
   3.1.60 失败根因(513 日志实证: 接通=0/能=0.00/低频=0.00, 源=PCM):
   publish 加的 count<16 门禁把系统实际输入(count 介于 2~15, 3.1.59 用 count<2
   时数据是通的)整个挡掉 → wave17 从未发布 → 全部能值归零 → 粒子消失/频谱停摆。
   本版:
     · 门禁恢复 count<2;
     · count<64 时视为系统预计算频带值, 均匀插值到 72 带(不再按 FFT bin 分带);
       count>=64 才走 q(u)=(22^u-1)/21 对数频带 + 0.7pk/0.3rms 分析;
     · 能量改 FM 17 严格语义(runtime-loader.asm 0x5894/0x5a5c/0x5df0 实证):
       全带原始最大值 / 全局慢衰减峰(0.985) —— 该比值与输入归一化刻度无关,
       天然有 kick→1.0 / 间歇→0.3~0.6 的摆动, excess 包络才能逐拍触发;
       (3.1.59 失败=每带各自归一后取 max 被钉死 0.74~0.78;
        3.1.60 的 72 段均值在系统预平滑幅度上同样有钉死风险)
     · 显示频谱保持 16 系统 verified 外观: per-band AGC(0.985/0.015)
       + 全局 maximum×0.12 地板 + pow1.35 + 三角重映射 + 0.72/0.20/0.08
       + 0.84/0.08/0.08 邻域平滑(DIReferenceSpectrum.h 逐行同构);
     · 一次性诊断日志: 记录两个钩子实际喂的 count 与样本范围, 供下轮校准。 */
#import <os/lock.h>
#include <math.h>
static os_unfair_lock diW17Lock=OS_UNFAIR_LOCK_INIT;
static float diW17Peak[72],diW17EMagPeak=0;
static int diW17Tokens[8],diW17Meta=-1,diW17Demand=-1;
static uint64_t diW17Sequence=0,diW17ReadSeq=0;
static CFTimeInterval diW17Published=0,diW17ReadAt=0;
static BOOL diW17Ready=NO,diW17LoggedInit=NO,diW17LoggedAmp=NO;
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
/* 显示频谱整形: 输入=72 带原始值, 输出=16 系统 verified 外观(原地写回) */
static void diW17ShapeLook(float *values,float maximum,float out[72]){
 float normalized[72],shaped[72];
 for(int b=0;b<72;b++){
  float v=values[b];
  diW17Peak[b]=v>diW17Peak[b]?v:0.985f*diW17Peak[b]+0.015f*v;
  float denom=fmaxf(0.001f,fmaxf(diW17Peak[b],maximum*0.12f));
  normalized[b]=powf(fminf(1,v/denom),1.35f);
 }
 for(int i=0;i<72;i++){
  float t=i/72.0f;
  float tri=1-fabsf(2*fmodf(t*2,1)-1);
  float pos=(0.055f+0.705f*tri)*71;
  int j=(int)floorf(pos);float frac=pos-j;
  float main=normalized[j]*(1-frac)+normalized[j<70?j+1:71]*frac;
  float pos2=(fmodf(0.11f+0.47f*t,0.52f)+0.08f)*71;
  int k=(int)floorf(pos2);float g=pos2-k;
  float secondary=normalized[k]*(1-g)+normalized[k<70?k+1:71]*g;
  float nearby=fmaxf(main,fmaxf(normalized[j>0?j-1:0],normalized[j<69?j+2:71]));
  shaped[i]=fminf(1,fmaxf(secondary*0.16f,0.72f*main+0.20f*secondary+0.08f*nearby));
 }
 for(int i=0;i<72;i++)
  out[i]=0.84f*shaped[i]+0.08f*shaped[(i+71)%72]+0.08f*shaped[(i+1)%72];
}
static void diW17Publish(const float *samples,NSUInteger count,BOOL fromAmp){
 if(!samples || count<2 || !diW17InitChannel())return;
 /* 一次性诊断: 系统实际输入的规模与量程(下一份日志可直接校准管线) */
 if(fromAmp?!diW17LoggedAmp:!diW17LoggedInit){
  float mn=1e9f,mx=-1e9f;
  for(NSUInteger i=0;i<count&&i<64;i++){float v=samples[i];if(isfinite(v)){mn=fminf(mn,v);mx=fmaxf(mx,v);}}
  if(fromAmp)diW17LoggedAmp=YES;else diW17LoggedInit=YES;
  RLog(@"[律动输入315] wave17诊断: %s count=%lu 样本范围=[%.3f,%.3f] s0=%.3f mid=%.3f",
       fromAmp?"amplitudes":"fft",(unsigned long)count,mn,mx,samples[0],samples[count/2]);
 }
 uint64_t demand=0;notify_get_state(diW17Demand,&demand);
 uint64_t nowMS=(uint64_t)(CACurrentMediaTime()*1000);
 if(!demand || nowMS<demand || nowMS-demand>1500)return;
 os_unfair_lock_lock(&diW17Lock);
 CFTimeInterval now=CACurrentMediaTime();
 if(now-diW17Published<1.0/60){os_unfair_lock_unlock(&diW17Lock);return;}
 diW17Published=now;count=MIN(count,(NSUInteger)512);
 float values[72],maximum=0.0001f,out[72];
 if(count>=64){
  /* 大数组: 按 FFT 频谱处理, q(u) 对数频带 + 0.7pk/0.3rms(16/FM 同构) */
  int usable=(int)count/2;
  if(usable<8)usable=(int)count;
  if(usable>256)usable=256;
  int hiMax=usable-2;if(hiMax<4)hiMax=4;
  for(int b=0;b<72;b++){
   float u=b/72.0f;
   int lo=(int)floorf((powf(22,u)-1)/21*hiMax);
   int hi=(int)ceilf((powf(22,(b+1)/72.0f)-1)/21*hiMax);
   if(hi<=lo)hi=lo+2;
   if(hi>usable-1)hi=usable-1;
   float pk=0,ss=0;
   for(int k=lo+1;k<=hi;k++){
    float v=samples[k];
    if(!isfinite(v))v=0;
    float a=fabsf(v);
    pk=fmaxf(pk,a);ss+=v*v;
   }
   values[b]=(0.7f*pk+0.3f*sqrtf(ss/fmaxf(1,hi-lo)))*(1+3.5f*u);
   maximum=fmaxf(maximum,values[b]);
  }
  if(maximum<=0.0002f){ /* 正半谱全 0: 退回全长重算 */
   hiMax=(int)count-2;if(hiMax<4)hiMax=4;
   for(int b=0;b<72;b++){
    float u=b/72.0f;
    int lo=(int)floorf((powf(22,u)-1)/21*hiMax);
    int hi=(int)ceilf((powf(22,(b+1)/72.0f)-1)/21*hiMax);
    if(hi<=lo)hi=lo+2;
    if(hi>(int)count-1)hi=(int)count-1;
    float pk=0,ss=0;
    for(int k=lo+1;k<=hi;k++){
     float v=samples[k];
     if(!isfinite(v))v=0;
     float a=fabsf(v);
     pk=fmaxf(pk,a);ss+=v*v;
    }
    values[b]=(0.7f*pk+0.3f*sqrtf(ss/fmaxf(1,hi-lo)))*(1+3.5f*u);
    maximum=fmaxf(maximum,values[b]);
   }
  }
 }else{
  /* 小数组: 系统预计算的频带值, 均匀插值到 72 带 */
  for(int b=0;b<72;b++){
   float pos=(float)b*(float)(count-1)/71.0f;
   int lo=(int)pos,hi=MIN((int)count-1,lo+1);float t=pos-lo;
   float a=fabsf(samples[lo]),c=fabsf(samples[hi]);
   if(!isfinite(a))a=0;if(!isfinite(c))c=0;
   values[b]=(a*(1-t)+c*t)*(1+3.5f*(b/72.0f));
   maximum=fmaxf(maximum,values[b]);
  }
 }
 diW17ShapeLook(values,maximum,out);
 /* FM 17 能量语义: 全带原始最大值 / 全局慢衰减峰 —— 归一化无关的摆动 */
 diW17EMagPeak=maximum>diW17EMagPeak?maximum:diW17EMagPeak*0.985f;
 float e=fminf(1.0f,fmaxf(0.0f,maximum/fmaxf(0.001f,diW17EMagPeak)));
 /* 64 段打包(8×8 state), 72→64 最近邻: 客户端 64→72 线性插值还原 */
 for(int b=0;b<8;b++){
  uint64_t value=0;
  for(int j=0;j<8;j++){
   int i=(int)((float)(b*8+j)*71.0f/63.0f+0.5f);if(i>71)i=71;
   float v=out[i];if(v<0)v=0;if(v>1)v=1;
   value|=(uint64_t)lrintf(v*255)<<(8*j);
  }
  notify_set_state(diW17Tokens[b],value);
 }
 uint64_t meta=(++diW17Sequence & 0x00ffffffffffffffULL)|((uint64_t)lrintf(e*255)<<56);
 notify_set_state(diW17Meta,meta);
 os_unfair_lock_unlock(&diW17Lock);
}
static id (*diW17InitOrig)(id,SEL,const float *,NSUInteger,float,id)=NULL;
static void (*diW17AmpOrig)(id,SEL,id)=NULL;
static id diW17Init(id self,SEL cmd,const float *data,NSUInteger count,float rate,id settings){
 diW17Publish(data,count,NO);return diW17InitOrig(self,cmd,data,count,rate,settings);
}
static void diW17Amplitudes(id self,SEL cmd,id values){
 diW17AmpOrig(self,cmd,values);
 if(![values isKindOfClass:NSArray.class])return;
 float buffer[512];NSUInteger n=MIN((NSUInteger)512,[values count]);
 for(NSUInteger i=0;i<n;i++){id v=values[i];buffer[i]=[v respondsToSelector:@selector(floatValue)]?[v floatValue]:0;}
 diW17Publish(buffer,n,YES);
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
