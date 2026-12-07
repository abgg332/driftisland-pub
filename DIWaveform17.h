/* iOS17 system waveform adapter. Hook ABI confirmed against reference runtime
   0x50fc (float samples*, NSUInteger count, float sampleRate, id settings),
   0x51c8 (NSArray amplitudes).
   ===== 3.1.60: 整条管线换成 16 系统 diReferenceSpectrum 的同款算法 =====
   3.1.59 的失败点(512 日志探针实证: 能=0.74~0.78 几乎钉死, 超出仅一次 0.12):
   每带各自 AGC 归一(diW17Peak[b] 攻击即达峰)把每一段都顶在自己峰值的 ~1.0 附近,
   低 16 段取 max 自然也钉死 → excess=E-(base*1.08+0.025) 几乎恒 0 → 缩放/粒子/频谱
   全部不跟随。而 16 系统(用户认可"完美")的 verified 算法是:
     · q(u)=(22^u-1)/21 对数频带映射, 每带 0.7·peak+0.3·rms, 高频 (1+3.5u) 倾斜
     · 每带 AGC 峰(快攻/0.985·old+0.015·v 慢落), 分母 max(每带峰, 全带max×0.12)
     · pow(x,1.35) + 三角重映射 + 0.72main/0.20secondary/0.08nearby + 邻域平滑
   FM 的 17 路径(asm 实证)同构: Runtime 每带 0.7peak+0.3rms(0x5894 循环),
   能量=全带最大值经单一全局慢衰减峰值归一后写 meta 高 8 位。
   这里把 16 的算法原样搬来, 输入从 PCM 512 点时域换成系统 FFT 频谱幅度
   (正频带 usable=count/2, 与 16 的 512 点 FFT 前 256 个正 bin 对齐);
   能量回到 16 同款"72 段均值"语义(gDIFxEnergy 一致), 不再做额外平滑。 */
#import <os/lock.h>
#include <math.h>
static os_unfair_lock diW17Lock=OS_UNFAIR_LOCK_INIT;
static float diW17Peak[72];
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
/* 16 系统 verified 管线: 输入=频谱幅度数组, 输出=整形后 72 段 + 能量 */
static void diW17Spectrum16(const float *samples,NSUInteger count,float out[72],float *energy){
 int usable=(int)count/2;
 if(usable<8)usable=(int)count;
 if(usable>256)usable=256;
 float values[72],maximum=0.0001f,shaped[72];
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
   if(!isfinite(v)||v<0)v=0;
   pk=fmaxf(pk,v);ss+=v*v;
  }
  values[b]=(0.7f*pk+0.3f*sqrtf(ss/fmaxf(1,hi-lo)))*(1+3.5f*u);
  maximum=fmaxf(maximum,values[b]);
 }
 /* 兜底: 若按半长取带全为 0(输入可能是全长幅度而非正负半谱), 退回全长重算 */
 if(maximum<=0.0002f && (int)count>=16){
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
    if(!isfinite(v)||v<0)v=0;
    pk=fmaxf(pk,v);ss+=v*v;
   }
   values[b]=(0.7f*pk+0.3f*sqrtf(ss/fmaxf(1,hi-lo)))*(1+3.5f*u);
   maximum=fmaxf(maximum,values[b]);
  }
 }
 float normalized[72];
 for(int b=0;b<72;b++){
  float v=values[b];
  diW17Peak[b]=v>diW17Peak[b]?v:0.985f*diW17Peak[b]+0.015f*v;
  float denom=fmaxf(0.001f,fmaxf(diW17Peak[b],maximum*0.12f));
  normalized[b]=powf(fminf(1,v/denom),1.35f);
 }
 /* 三角重映射 + 0.72/0.20/0.08 + 邻域平滑 —— 与 DIReferenceSpectrum.h 逐行同构 */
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
 float e=0;
 for(int i=0;i<72;i++){
  float v=0.84f*shaped[i]+0.08f*shaped[(i+71)%72]+0.08f*shaped[(i+1)%72];
  out[i]=v;e+=v;
 }
 *energy=e/72.0f;
}
static void diW17Publish(const float *samples,NSUInteger count){
 if(!samples || count<16 || !diW17InitChannel())return;
 uint64_t demand=0;notify_get_state(diW17Demand,&demand);
 uint64_t nowMS=(uint64_t)(CACurrentMediaTime()*1000);
 if(!demand || nowMS<demand || nowMS-demand>1500)return;
 os_unfair_lock_lock(&diW17Lock);
 CFTimeInterval now=CACurrentMediaTime();
 if(now-diW17Published<1.0/60){os_unfair_lock_unlock(&diW17Lock);return;}
 diW17Published=now;count=MIN(count,(NSUInteger)512);
 float out[72],e=0;
 diW17Spectrum16(samples,count,out,&e);
 /* 64 段打包(8×8 state), 72→64 取最近邻: 客户端 64→72 线性插值还原 */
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
