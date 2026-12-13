/* 372 native recipes; include after DIIslandBackground324.inc.
 * Existing exact-container hooks/heartbeat retain the 371 entry-point names.
 * One scoped content-layout hook; no third-party resources or new timer.
 */
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdlib.h>

static BOOL diStarOn371=NO;
static NSInteger diStarStyle371=1;
static NSHashTable<UIView *> *diStarHosts371;
static char kDIStarSurface371;
static CFTimeInterval diStarDiscoverUntil371,diStarDiscoverAt371;
static void diStarHost371(UIView *host);
static void diStarStop371(void);

// Native-scale transparent canvases are part of the original particle recipes.
static UIImage *diStarTexture371(NSInteger kind){
    static NSMutableDictionary<NSNumber *,UIImage *> *textures;
    if(!textures)textures=[NSMutableDictionary dictionary];
    UIImage *image=textures[@(kind)];if(image)return image;
    CGFloat side=kind==0?2.6:kind==1?6.0:kind==2?9.0:4.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side,side),NO,0);
    CGContextRef c=UIGraphicsGetCurrentContext();
    if(c){
        if(kind==0){
            CGContextSetFillColorWithColor(c,[UIColor colorWithRed:.8 green:.9 blue:1 alpha:.9].CGColor);
            CGContextFillEllipseInRect(c,CGRectMake(0,0,side,side));
        }else if(kind==3){
            CGContextSetFillColorWithColor(c,UIColor.whiteColor.CGColor);
            CGContextFillEllipseInRect(c,CGRectMake(0,0,4,4));
        }else if(kind==1){
            // Original six-sided path is deliberately offset/clipped on 6x6.
            CGContextMoveToPoint(c,7.8,6);
            for(int i=1;i<=6;i++){double a=i*2*M_PI/6;CGContextAddLineToPoint(c,6+cos(a)*1.8,6+sin(a)*1.8);}
            CGContextClosePath(c);CGContextSetFillColorWithColor(c,UIColor.whiteColor.CGColor);CGContextFillPath(c);
        }else{
            // Preserve the source's 9x9 canvas and offset five-point path.
            CGContextMoveToPoint(c,10.8,9);
            for(int i=1;i<=5;i++){
                double a=i*2*M_PI/5-M_PI_2+M_PI/5;
                CGContextAddLineToPoint(c,9+cos(a)*.7200000000000001,9+sin(a)*.7200000000000001);
                a=(i+.5)*2*M_PI/5-M_PI_2;
                CGContextAddLineToPoint(c,9+cos(a)*1.8,9+sin(a)*1.8);
            }
            CGContextClosePath(c);CGContextSetFillColorWithColor(c,UIColor.yellowColor.CGColor);CGContextFillPath(c);
        }
        image=UIGraphicsGetImageFromCurrentImageContext();
    }
    UIGraphicsEndImageContext();if(image)textures[@(kind)]=image;return image;
}
static CAEmitterLayer *diStarStyleTwo371(CGSize size){
    UIImage *dot=diStarTexture371(3);if(!dot.CGImage)return nil;
    NSArray<UIColor *> *palette=@[UIColor.whiteColor,
        [UIColor colorWithRed:.8 green:.9 blue:1 alpha:1],
        [UIColor colorWithRed:1 green:.95 blue:.8 alpha:1],
        [UIColor colorWithRed:.9 green:.9 blue:1 alpha:1],
        [UIColor colorWithRed:.85 green:.95 blue:.9 alpha:1]];
    NSMutableArray *cells=[NSMutableArray arrayWithCapacity:5];
    for(UIColor *color in palette){
        CAEmitterCell *c=[CAEmitterCell emitterCell];c.contents=(__bridge id)dot.CGImage;
        c.birthRate=10;c.lifetime=10;c.velocity=0;c.scale=.1;c.scaleRange=.01;
        c.alphaSpeed=arc4random_uniform(2)?.2f:-.2f;c.alphaRange=.4f;
        c.color=color.CGColor;c.emissionRange=2*M_PI;[cells addObject:c];
    }
    CAEmitterLayer *e=[CAEmitterLayer layer];e.name=@"DriftIsland.Star371.Style2";
    e.emitterSize=size;e.emitterPosition=CGPointMake(size.width*.5,size.height*.5);
    e.emitterShape=kCAEmitterLayerRectangle;e.emitterMode=kCAEmitterLayerSurface;
    e.renderMode=kCAEmitterLayerOldestFirst;e.emitterCells=cells;return e;
}

// Style-one factory follows below after its independently audited recipe.
static NSArray<CAEmitterLayer *> *diStarStyleOne371(CGSize size){
    NSMutableArray *layers=[NSMutableArray arrayWithCapacity:3];const double speed=10;
    for(NSInteger i=0;i<3;i++){
        UIImage *image=diStarTexture371(i);if(!image.CGImage)return @[];
        CAEmitterCell *c=[CAEmitterCell emitterCell];c.contents=(__bridge id)image.CGImage;
        c.name=@"DriftIslandStar371Cell";c.birthRate=i==0?12:i==1?9:6;
        c.lifetime=size.height/(speed*(i==0?.5:i==1?.3:.4));
        c.velocity=speed*(i==0?1:i==1?.5:.7);
        c.yAcceleration=speed*(i==0?.3:i==1?.1:.2);
        c.scale=i==0?.3:i==1?.2:.35;c.scaleRange=.1;
        c.color=(i==0?[UIColor colorWithRed:.8 green:.9 blue:1 alpha:1]:i==1?UIColor.whiteColor:UIColor.yellowColor).CGColor;
        c.alphaRange=.8f;c.alphaSpeed=i==1?-.05f:-.1f;
        c.emissionLongitude=M_PI;c.emissionRange=i==0?.1:i==1?.5:.3;
        if(i==1){c.spin=1;c.spinRange=2;c.xAcceleration=10;}
        if(i==2){c.spin=.5;c.spinRange=1;}
        CAEmitterLayer *e=[CAEmitterLayer layer];
        e.name=[NSString stringWithFormat:@"DriftIsland.Star371.Style1.%ld",(long)i];
        e.emitterShape=kCAEmitterLayerLine;e.emitterMode=kCAEmitterLayerSurface;
        e.renderMode=i==0?kCAEmitterLayerUnordered:kCAEmitterLayerAdditive;
        e.emitterSize=CGSizeMake(size.width,1);e.emitterPosition=CGPointMake(size.width*.5,0);
        e.emitterCells=@[c];[layers addObject:e];
    }
    return layers;
}

/* 372: recipes above are byte-for-byte 371. Stable S=10 is intentional;
 * original initial mount used S=5 before its first layout switched to S=10.
 * Only the content class gets a new scoped hook. No timer/geometry mirror.
 */
@interface DIStarSurface372 : UIView @end
@implementation DIStarSurface372 @end
@interface DIStarState372 : NSObject
@property(nonatomic,weak) UIView *host;
@property(nonatomic,strong) DIStarSurface372 *surface;
@property(nonatomic,strong) NSArray<CAEmitterLayer *> *emitters;
@property(nonatomic,weak) UIView *content;
@property(nonatomic,strong) CAEmitterLayer *contentEmitter;
@property(nonatomic,assign) CGFloat lifetimeHeight;
@property(nonatomic,assign) NSInteger style;
@property(nonatomic,assign) BOOL syncing;
@property(nonatomic,copy) NSString *lastLog;
@end
@implementation DIStarState372
- (void)dealloc {
    for(CAEmitterLayer *e in _emitters){e.birthRate=0;e.emitterCells=nil;[e removeFromSuperlayer];}
    _contentEmitter.birthRate=0;_contentEmitter.emitterCells=nil;[_contentEmitter removeFromSuperlayer];
}
@end

static NSUInteger diStarLogBudget372=180;
static char kDIStarContent372;
static BOOL diStarExactHost371(UIView *v){
    return v && [NSStringFromClass(v.class) isEqualToString:@"SBSystemApertureContainerView"];
}
static BOOL diStarExactContent372(UIView *v){
    return v && [NSStringFromClass(v.class) isEqualToString:@"_SBSystemApertureContainerViewContentView"];
}
static BOOL diStarSize372(CGSize s){return isfinite(s.width)&&isfinite(s.height)&&s.width>0&&s.height>0;}
static BOOL diStarShown372(UIView *v){
    if(!v.window || v.window.hidden)return NO;
    for(UIView *p=v;p;p=p.superview)if(p.hidden||p.alpha<.01||p.layer.hidden||p.layer.opacity<.01)return NO;
    return YES;
}
static BOOL diStarEligible372(UIView *host){
    return enabled&&diStarOn371&&!gLocked&&!gScreenOff328&&diStarExactHost371(host)
        &&diStarSize372(host.bounds.size)&&diStarShown372(host)&&!diRightSatellite335(host);
}
static BOOL diStarShadowZero372(UIView *host){
    SEL sel=NSSelectorFromString(@"shadowStyle");
    Method m=class_getInstanceMethod(host.class,sel);
    char result[32]={0};if(m)method_getReturnType(m,result,sizeof(result));
    const char *t=result;while(*t && strchr("rnNoORV",*t))t++;
    // Audited private ABI is int, not NSInteger (arm64 NSInteger is 64-bit).
    if(!m || method_getNumberOfArguments(m)!=2 || strcmp(t,@encode(int))!=0){
        static BOOL warned=NO;if(!warned && diStarLogBudget372){warned=YES;diStarLogBudget372--;
            RLog(@"[星空372] shadowStyle ABI拒绝 host=%p return=%s",host,result);}
        return NO;
    }
    return ((int(*)(id,SEL))objc_msgSend)(host,sel)==0;
}
static UIView *diStarOwner372(UIView *content){
    UIView *p=content.superview;
    for(NSUInteger n=0;p&&n<32;n++,p=p.superview)if(diStarExactHost371(p))return p;
    return nil;
}
static UIView *diStarFindContent372(UIView *host){
    NSMutableArray<UIView *> *q=[NSMutableArray arrayWithArray:host.subviews];NSUInteger i=0;
    while(i<q.count && i<64){
        UIView *v=q[i++];if(diStarExactContent372(v))return v;
        if(diStarExactHost371(v)||[v isKindOfClass:DIStarSurface372.class]||[v isKindOfClass:DIIslandBackground324.class])continue;
        for(UIView *child in v.subviews){if(q.count>=64)break;[q addObject:child];}
    }
    return nil;
}
static void diStarLog372(DIStarState372 *s,NSString *event){
    if(!s || !diStarLogBudget372)return;
    NSMutableString *detail=[NSMutableString string];
    NSArray<CAEmitterLayer *> *layers=s.style==1?s.emitters:(s.contentEmitter?@[s.contentEmitter]:@[]);
    for(CAEmitterLayer *e in layers)[detail appendFormat:@" emitter=%p super=%p birth=%.1f cells=%lu area=%@ pos=%@ hidden=%d",e,e.superlayer,e.birthRate,(unsigned long)e.emitterCells.count,NSStringFromCGSize(e.emitterSize),NSStringFromCGPoint(e.emitterPosition),e.hidden];
    NSString *sig=[NSString stringWithFormat:@"%@ style=%ld host=%p hb=%@ content=%p cb=%@ view=%p parent=%p hidden=%d%@",event,(long)s.style,s.host,NSStringFromCGRect(s.host.bounds),s.content,NSStringFromCGRect(s.content.bounds),s.surface,s.surface.superview,s.surface.hidden,detail];
    if([s.lastLog isEqualToString:sig])return;s.lastLog=sig;diStarLogBudget372--;
    RLog(@"[星空372] %@",sig);
}
static void diStarRemoveContent372(DIStarState372 *s,NSString *reason){
    if(!s.contentEmitter)return;
    diStarLog372(s,[@"detach-content:" stringByAppendingString:reason]);
    s.contentEmitter.birthRate=0;s.contentEmitter.emitterCells=nil;[s.contentEmitter removeFromSuperlayer];s.contentEmitter=nil;
    if(objc_getAssociatedObject(s.content,&kDIStarContent372)==s)
        objc_setAssociatedObject(s.content,&kDIStarContent372,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    s.content=nil;
}
static void diStarDetach372(UIView *host,NSString *reason){
    DIStarState372 *s=objc_getAssociatedObject(host,&kDIStarSurface371);if(!s)return;
    diStarLog372(s,[@"detach:" stringByAppendingString:reason]);
    for(CAEmitterLayer *e in s.emitters){e.birthRate=0;e.emitterCells=nil;[e removeFromSuperlayer];}
    s.emitters=nil;[s.surface removeFromSuperview];s.surface=nil;
    diStarRemoveContent372(s,reason);
    objc_setAssociatedObject(host,&kDIStarSurface371,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void diStarPause372(DIStarState372 *s){
    s.surface.hidden=YES;for(CAEmitterLayer *e in s.emitters)e.birthRate=0;
    s.contentEmitter.birthRate=0;s.contentEmitter.hidden=YES;
    diStarLog372(s,@"preserve-hidden");
}
static DIStarState372 *diStarStateFor372(UIView *host){
    if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];[diStarHosts371 addObject:host];
    DIStarState372 *s=objc_getAssociatedObject(host,&kDIStarSurface371);
    if(s && s.style!=diStarStyle371){diStarDetach372(host,@"style-change");s=nil;}
    if(!s){s=[DIStarState372 new];s.host=host;s.style=diStarStyle371;
        objc_setAssociatedObject(host,&kDIStarSurface371,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    return s;
}
static void diStarSyncContent372(DIStarState372 *s,UIView *content){
    if(s.content && s.content!=content)diStarRemoveContent372(s,@"content-replaced");
    if(!content || !content.window || diStarOwner372(content)!=s.host){diStarRemoveContent372(s,@"content-detached");return;}
    CGSize size=content.bounds.size;
    if(!diStarSize372(size)||size.height<45){diStarRemoveContent372(s,@"content-height<45");return;}
    BOOL active=diStarEligible372(s.host)&&diStarShown372(content);
    if(!s.contentEmitter && !active)return;
    BOOL created=NO;
    if(!s.contentEmitter){s.contentEmitter=diStarStyleTwo371(size);if(!s.contentEmitter)return;created=YES;}
    s.content=content;objc_setAssociatedObject(content,&kDIStarContent372,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CAEmitterLayer *e=s.contentEmitter;
    // Original content layer at index zero: no UIView, frame, radius or mask.
    if(e.superlayer!=content.layer || content.layer.sublayers.firstObject!=e)[content.layer insertSublayer:e atIndex:0];
    e.emitterSize=size;e.emitterPosition=CGPointMake(size.width*.5,size.height*.5);
    e.birthRate=active?1:0;e.hidden=!active;
    diStarLog372(s,created?@"inserted-content":@"content-sync");
}
static void diStarSyncOne372(DIStarState372 *s){
    UIView *host=s.host;CGSize size=host.bounds.size;if(!diStarSize372(size)){diStarPause372(s);return;}
    BOOL active=diStarEligible372(host)&&diStarShadowZero372(host);
    BOOL created=NO;
    if(!s.surface){
        DIStarSurface372 *v=[[DIStarSurface372 alloc]initWithFrame:host.bounds];
        v.backgroundColor=UIColor.clearColor;v.userInteractionEnabled=NO;v.accessibilityElementsHidden=YES;
        v.clipsToBounds=YES;v.layer.name=@"DriftIsland.Star372.Surface";s.surface=v;created=YES;
    }
    DIStarSurface372 *v=s.surface;v.frame=host.bounds;v.layer.cornerRadius=host.layer.cornerRadius;
    if(v.superview!=host || host.subviews.firstObject!=v)[host insertSubview:v atIndex:0];
    if(!s.emitters.count){s.emitters=diStarStyleOne371(size);s.lifetimeHeight=size.height;
        for(CAEmitterLayer *e in s.emitters)[v.layer addSublayer:e];}
    for(NSUInteger i=0;i<s.emitters.count;i++){
        CAEmitterLayer *e=s.emitters[i];e.frame=v.bounds;
        e.emitterSize=CGSizeMake(size.width,1);e.emitterPosition=CGPointMake(size.width*.5,0);
        if(fabs(s.lifetimeHeight-size.height)>.001){
            float life=size.height/(10*(i==0?.5:i==1?.3:.4));
            [e setValue:@(life) forKeyPath:@"emitterCells.DriftIslandStar371Cell.lifetime"];
        }
        e.birthRate=active?1:0;
    }
    s.lifetimeHeight=size.height;v.hidden=!active;
    diStarLog372(s,created?@"inserted-view":@"view-sync");
}
static void diStarContentPost372(UIView *content){
    if(!NSThread.isMainThread || !diStarExactContent372(content))return;
    DIStarState372 *old=objc_getAssociatedObject(content,&kDIStarContent372);
    UIView *host=diStarOwner372(content);
    if(old && (old.host!=host || !content.window))diStarRemoveContent372(old,@"content-moved");
    if(!host || !diStarOn371 || !enabled || diStarStyle371!=2)return;
    DIStarState372 *s=diStarStateFor372(host);if(s.syncing)return;s.syncing=YES;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    diStarSyncContent372(s,content);
    [CATransaction commit];s.syncing=NO;
}
static void diStarInstallContentHook372(void){
    static BOOL installed=NO;if(installed)return;
    Class cls=NSClassFromString(@"_SBSystemApertureContainerViewContentView");if(!cls)return;
    SEL sel=@selector(layoutSubviews);Method m=class_getInstanceMethod(cls,sel);
    char t[16]={0};if(m)method_getReturnType(m,t,sizeof(t));
    if(!m || strcmp(t,@encode(void)) || method_getNumberOfArguments(m)!=2)return;
    // Each hook owns its original IMP; never a shared/global original slot.
    __block IMP original=NULL;
    IMP replacement=imp_implementationWithBlock(^(__unsafe_unretained UIView *view){
        if(original)((void(*)(id,SEL))original)(view,sel);
        diStarContentPost372(view);
    });
    MSHookMessageEx(cls,sel,replacement,&original);installed=YES;
    if(diStarLogBudget372){diStarLogBudget372--;RLog(@"[星空372] content layout hook class=%@ original=%p replacement=%p",NSStringFromClass(cls),original,replacement);}
}
// Parent uses this AFTER its video sync, hiding only its own video renderer.
// Read-only: never hides native/third-party layers and never changes backing.
static BOOL diStarOwnsVideo372(UIView *host){
    if(!NSThread.isMainThread || !diStarEligible372(host))return NO;
    if(diStarStyle371==1)return diStarShadowZero372(host);
    UIView *content=diStarFindContent372(host);
    return content && diStarSize372(content.bounds.size)&&content.bounds.size.height>=45&&diStarShown372(content);
}
static void diStarStop371(void){
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{diStarStop371();});return;}
    for(UIView *host in diStarHosts371.allObjects){
        if(enabled&&diStarOn371&&(gLocked||gScreenOff328)&&host.window)
            diStarPause372(objc_getAssociatedObject(host,&kDIStarSurface371));
        else diStarDetach372(host,@"explicit-stop");
    }
}
static void diStarHost371(UIView *host){
    if(!NSThread.isMainThread || !diStarExactHost371(host))return;
    diStarInstallContentHook372();
    if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];[diStarHosts371 addObject:host];
    static BOOL competitorLogged=NO;
    if(!competitorLogged && NSClassFromString(@"dtjenlDTwtNOsWCf")){
        competitorLogged=YES;RLog(@"[星空372] 检测到原插件粒子类dtjenlDTwtNOsWCf；可能叠加，请卸载独立原星空插件再验收。本模块不改动第三方视图。");
    }
    if(!enabled||!diStarOn371){diStarDetach372(host,@"disabled");return;}
    if(!host.window){diStarDetach372(host,@"host-window-detached");return;}
    if(diRightSatellite335(host)){diStarDetach372(host,@"right-satellite");return;}
    DIStarState372 *s=diStarStateFor372(host);if(s.syncing)return;
    if(gLocked||gScreenOff328){diStarPause372(s);return;}
    s.syncing=YES;[CATransaction begin];[CATransaction setDisableActions:YES];
    if(diStarStyle371==1)diStarSyncOne372(s);
    else diStarSyncContent372(s,diStarFindContent372(host));
    [CATransaction commit];s.syncing=NO;
}
static void diStarTick371(void){
    if(!NSThread.isMainThread)return;
    // Preference IO stays in the existing heartbeat, never in layout hooks.
    BOOL on=pBool(@"starBackgroundOn",NO);NSInteger style=pInt(@"starBackgroundStyle",1);if(style!=2)style=1;
    BOOL newlyOn=on&&!diStarOn371,changed=style!=diStarStyle371;
    if(!enabled||!on||changed)for(UIView *host in diStarHosts371.allObjects)diStarDetach372(host,changed?@"style-change":@"disabled");
    diStarOn371=on;diStarStyle371=style;
    if(!enabled||!on)return;
    diStarInstallContentHook372();
    if(gLocked||gScreenOff328){diStarStop371();return;}
    CFTimeInterval now=CACurrentMediaTime();
    if(newlyOn||changed){diStarDiscoverUntil371=now+3;diStarDiscoverAt371=0;}
    if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];
    for(DIIslandBackground324 *v in diBackgrounds324.allObjects)if(diStarExactHost371(v.host))[diStarHosts371 addObject:v.host];
    for(UIView *host in hostTable.allObjects)if(diStarExactHost371(host))[diStarHosts371 addObject:host];
    if(now<=diStarDiscoverUntil371 && now-diStarDiscoverAt371>=.5){
        diStarDiscoverAt371=now;
        for(UIScene *scene in UIApplication.sharedApplication.connectedScenes){
            if(![scene isKindOfClass:UIWindowScene.class])continue;
            for(UIWindow *win in ((UIWindowScene *)scene).windows){
                if(![NSStringFromClass(win.class) containsString:@"SystemAperture"])continue;
                NSMutableArray<UIView *> *q=[NSMutableArray arrayWithObject:win];NSUInteger i=0;
                while(i<q.count&&i<240){UIView *node=q[i++];
                    if(diStarExactHost371(node)){diStarHost371(node);continue;}
                    for(UIView *child in node.subviews){if(q.count>=240)break;[q addObject:child];}
                }
            }
        }
    }
    for(UIView *host in diStarHosts371.allObjects)diStarHost371(host);
}
