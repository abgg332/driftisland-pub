/* Independent native background recipes; included after DIIslandBackground324.inc.
 * Only the existing exact-container hooks/heartbeat call the three entry points.
 * No third-party dylib/resource, system-content hook, timer or display link.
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

@interface DIStarSurface371 : UIView
@property(nonatomic,weak) UIView *diHost371;
@property(nonatomic,assign) NSInteger diStyle371;
@property(nonatomic,strong) NSArray<CAEmitterLayer *> *diEmitters371;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *diCurves371;
@property(nonatomic,assign) BOOL diSyncing371;
@property(nonatomic,assign) CGFloat diLifetimeHeight371;
- (void)diSync371;
- (void)diClear371;
@end

static BOOL diStarExactHost371(UIView *host){
    return host && [NSStringFromClass(host.class) isEqualToString:@"SBSystemApertureContainerView"];
}
static BOOL diStarVisible371(UIView *host){
    if(!enabled || !diStarOn371 || gLocked || gScreenOff328 || !host.window || host.window.hidden)return NO;
    if(![NSStringFromClass(host.window.class) containsString:@"SystemAperture"])return NO;
    if(!isfinite(host.bounds.size.width) || !isfinite(host.bounds.size.height) || host.bounds.size.width<2 || host.bounds.size.height<2)return NO;
    for(UIView *v=host;v;v=v.superview){
        if(v.hidden || v.alpha<.01 || v.layer.hidden || v.layer.opacity<.01)return NO;
        if(v!=host && diStarExactHost371(v))return NO;
    }
    if(diRightSatellite335(host))return NO;
    if(diStarStyle371==1){
        SEL shadow=NSSelectorFromString(@"shadowStyle");
        // Original gate is shadowStyle==0; absent private API fails closed.
        return [host respondsToSelector:shadow] && ((NSInteger(*)(id,SEL))objc_msgSend)(host,shadow)==0;
    }
    // Original style two tests the CONTENT view, not the container's bounds.
    // A bounded local walk observes that view without adding another hook.
    NSMutableArray<UIView *> *queue=[NSMutableArray arrayWithArray:host.subviews];NSUInteger cursor=0;
    while(cursor<queue.count && cursor<64){
        UIView *v=queue[cursor++];
        if([v isKindOfClass:DIStarSurface371.class] || [v isKindOfClass:DIIslandBackground324.class] || diStarExactHost371(v))continue;
        if([NSStringFromClass(v.class) isEqualToString:@"_SBSystemApertureContainerViewContentView"]){
            if(v.hidden || v.alpha<.01 || v.bounds.size.height<45)return NO;
            for(UIView *p=v.superview;p && p!=host;p=p.superview)if(p.hidden || p.alpha<.01)return NO;
            return YES;
        }
        if(queue.count<64)[queue addObjectsFromArray:v.subviews];
    }
    return NO;
}

@implementation DIStarSurface371
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.userInteractionEnabled=NO;self.accessibilityElementsHidden=YES;
        self.clipsToBounds=YES;
        // The source particles are transparent. Black restores their native
        // island backing and visually replaces only our lower video sibling.
        self.backgroundColor=UIColor.blackColor;
        self.layer.name=@"DriftIsland.Star371.Surface";
        self.layer.actions=@{@"bounds":NSNull.null,@"position":NSNull.null,@"cornerRadius":NSNull.null};
        self.layer.cornerCurve=kCACornerCurveContinuous;
        _diCurves371=[NSMutableDictionary dictionary];
    }
    return self;
}
- (void)diClear371 {
    [CATransaction begin];[CATransaction setDisableActions:YES];
    for(CAEmitterLayer *e in self.diEmitters371){e.birthRate=0;e.emitterCells=nil;[e removeAllAnimations];[e removeFromSuperlayer];}
    self.diEmitters371=nil;[self.layer removeAllAnimations];[self.diCurves371 removeAllObjects];
    [CATransaction commit];
}
- (void)diSync371 {
    if(self.diSyncing371)return;self.diSyncing371=YES;
    UIView *host=self.diHost371;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    CGRect b=host.bounds;
    self.layer.anchorPoint=CGPointZero;self.layer.position=b.origin;
    self.layer.bounds=(CGRect){CGPointZero,b.size};
    CGFloat radius=host.layer.cornerRadius;
    DIIslandBackground324 *video=objc_getAssociatedObject(host,&kDIBackground324);
    // Reuse the background's exact animation source where available, even if
    // its own video is disabled. Never inherit its hidden/alpha state.
    CALayer *source=video.animationSource327?:host.layer;
    if(fabs(source.bounds.size.width-b.size.width)>1 || fabs(source.bounds.size.height-b.size.height)>1)source=host.layer;
    // On the first layout the video surface may not have selected its source
    // yet. Use the same bounded local geometry probe, excluding our renderers.
    BOOL sourceHasBounds=NO;
    for(NSString *key in source.animationKeys){BOOL has=NO;diBGAnimation327([source animationForKey:key],0,0,&has,0);sourceHasBounds|=has;}
    if(!sourceHasBounds){
        NSMutableArray<CALayer *> *queue=[NSMutableArray arrayWithObject:host.layer];NSUInteger cursor=0;
        while(cursor<queue.count && cursor<48){
            CALayer *node=queue[cursor++];BOOL found=NO;
            if(fabs(node.bounds.size.width-b.size.width)<1 && fabs(node.bounds.size.height-b.size.height)<1){
                for(NSString *key in node.animationKeys){BOOL has=NO;diBGAnimation327([node animationForKey:key],0,0,&has,0);if(has){found=YES;break;}}
            }
            if(found){source=node;break;}
            for(CALayer *child in node.sublayers)if(child!=self.layer && child!=video.layer && queue.count<48)[queue addObject:child];
        }
    }
    if(source.cornerRadius>.1)radius=source.cornerRadius;
    self.layer.cornerRadius=radius>.1?radius:MIN(b.size.width,b.size.height)*.5;
    self.layer.cornerCurve=source.cornerCurve;
    if(!self.diEmitters371.count){
        if(self.diStyle371==1)self.diEmitters371=diStarStyleOne371(b.size);
        else {CAEmitterLayer *e=diStarStyleTwo371(b.size);self.diEmitters371=e?@[e]:@[];}
        for(CAEmitterLayer *e in self.diEmitters371){
            e.actions=@{@"bounds":NSNull.null,@"position":NSNull.null,@"emitterSize":NSNull.null,@"emitterPosition":NSNull.null};
            e.anchorPoint=CGPointZero;e.position=CGPointZero;[self.layer addSublayer:e];
        }
    }
    for(CAEmitterLayer *e in self.diEmitters371){
        e.bounds=(CGRect){CGPointZero,b.size};
        CGSize area=self.diStyle371==1?CGSizeMake(b.size.width,1):b.size;
        CGPoint origin=CGPointMake(b.size.width*.5,self.diStyle371==1?0:b.size.height*.5);
        if(!CGSizeEqualToSize(e.emitterSize,area))e.emitterSize=area;
        if(!CGPointEqualToPoint(e.emitterPosition,origin))e.emitterPosition=origin;
        // Keep cells alive during layout; only adjust lifetime when H changes.
        if(self.diStyle371==1 && fabs(self.diLifetimeHeight371-b.size.height)>.001){
            NSUInteger i=[self.diEmitters371 indexOfObjectIdenticalTo:e];
            float life=b.size.height/(10*(i==0?.5:i==1?.3:.4));
            [e setValue:@(life) forKeyPath:@"emitterCells.DriftIslandStar371Cell.lifetime"];
        }
    }
    self.diLifetimeHeight371=b.size.height;
    // Mirror only validated bounds/radius curves using the existing helper.
    // CA performs interpolation; no presentation sampling or polling loop.
    NSMutableSet<NSString *> *live=[NSMutableSet set];
    if(CGPointEqualToPoint(source.bounds.origin,CGPointZero) && source.speed==1){
        for(NSString *key in source.animationKeys){
            CAAnimation *original=[source animationForKey:key];BOOL bounds=NO;
            CAAnimation *curve=diBGAnimation327(original,0,0,&bounds,0);if(!curve)continue;
            NSString *dest=[@"di.star371.geometry." stringByAppendingString:key];
            NSString *signature=diBGSignature327(original,0);[live addObject:dest];
            if(![self.diCurves371[dest] isEqualToString:signature] || ![self.layer animationForKey:dest]){
                if(curve.beginTime!=0)curve.beginTime=[self.layer convertTime:original.beginTime fromLayer:source];
                [self.layer addAnimation:curve forKey:dest];self.diCurves371[dest]=signature;
            }
            if(source.cornerRadius<.1 && bounds){
                NSString *rdest=[dest stringByAppendingString:@".radius"];[live addObject:rdest];
                if(![self.diCurves371[rdest] isEqualToString:signature] || ![self.layer animationForKey:rdest]){
                    BOOL ignored=NO;CAAnimation *r=diBGAnimation327(original,2,0,&ignored,0);
                    if(r){if(r.beginTime!=0)r.beginTime=[self.layer convertTime:original.beginTime fromLayer:source];
                        [self.layer addAnimation:r forKey:rdest];self.diCurves371[rdest]=signature;}
                }
            }
        }
    }
    for(NSString *key in self.diCurves371.allKeys)if(![live containsObject:key]){[self.layer removeAnimationForKey:key];[self.diCurves371 removeObjectForKey:key];}
    [CATransaction commit];self.diSyncing371=NO;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if(!self.window){[self diClear371];[self removeFromSuperview];}
}
- (void)dealloc {for(CAEmitterLayer *e in _diEmitters371){e.birthRate=0;e.emitterCells=nil;}}
@end

static void diStarDetach371(UIView *host){
    DIStarSurface371 *v=objc_getAssociatedObject(host,&kDIStarSurface371);
    if(!v)return;[v diClear371];[v removeFromSuperview];
    objc_setAssociatedObject(host,&kDIStarSurface371,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void diStarStop371(void){
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{diStarStop371();});return;}
    for(UIView *host in diStarHosts371.allObjects)diStarDetach371(host);
}
static void diStarHost371(UIView *host){
    if(!NSThread.isMainThread || !diStarExactHost371(host))return;
    if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];
    [diStarHosts371 addObject:host];
    if(!diStarVisible371(host)){diStarDetach371(host);return;}
    static BOOL mounting=NO;if(mounting)return;mounting=YES;
    DIStarSurface371 *v=objc_getAssociatedObject(host,&kDIStarSurface371);
    if(v && v.diStyle371!=diStarStyle371){diStarDetach371(host);v=nil;}
    if(!v){v=[[DIStarSurface371 alloc]initWithFrame:host.bounds];v.diHost371=host;v.diStyle371=diStarStyle371;
        objc_setAssociatedObject(host,&kDIStarSurface371,v,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        RLog(@"[星空371] 已挂款式%ld host=%@ bounds=%@",(long)diStarStyle371,NSStringFromClass(host.class),NSStringFromCGRect(host.bounds));}
    DIIslandBackground324 *video=objc_getAssociatedObject(host,&kDIBackground324);
    BOOL videoMounted=video && video.superview==host;
    if(v.superview!=host){
        if(videoMounted)[host insertSubview:v aboveSubview:video];
        else [host insertSubview:v atIndex:0];
    }else{
        // Only reorder our surface. Never raise above any native foreground.
        NSUInteger vi=[host.subviews indexOfObjectIdenticalTo:v];
        NSUInteger bi=videoMounted?[host.subviews indexOfObjectIdenticalTo:video]:NSNotFound;
        if(videoMounted && bi!=NSNotFound && vi!=bi+1)[host insertSubview:v aboveSubview:video];
        else if(!videoMounted && vi!=0)[host insertSubview:v atIndex:0];
    }
    [v diSync371];mounting=NO;
}
static void diStarTick371(void){
    if(!NSThread.isMainThread)return;
    if(!enabled || gLocked || gScreenOff328){diStarStop371();return;}
    // pBool/pInt synchronize CFPreferences; never call them from layout hooks.
    BOOL on=pBool(@"starBackgroundOn",NO);
    NSInteger style=pInt(@"starBackgroundStyle",1);if(style!=2)style=1;
    BOOL newlyOn=on&&!diStarOn371,changed=style!=diStarStyle371;
    if(!on || changed)diStarStop371();
    diStarOn371=on;diStarStyle371=style;if(!on)return;
    CFTimeInterval now=CACurrentMediaTime();
    if(newlyOn){diStarDiscoverUntil371=now+3;diStarDiscoverAt371=0;}
    // Existing background registry and observed exact hooks are the primary
    // source. They also survive stop/resume without retaining system views.
    for(DIIslandBackground324 *v in diBackgrounds324.allObjects)if(diStarExactHost371(v.host)){
        if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];[diStarHosts371 addObject:v.host];
    }
    for(UIView *host in hostTable.allObjects)if(diStarExactHost371(host)){
        if(!diStarHosts371)diStarHosts371=[NSHashTable weakObjectsHashTable];[diStarHosts371 addObject:host];
    }
    // Bounded bootstrap only for already-present containers. No persistent
    // whole-window discovery; future hosts arrive via the existing hooks.
    if(now<=diStarDiscoverUntil371 && now-diStarDiscoverAt371>=.5){
        diStarDiscoverAt371=now;
        for(UIScene *scene in UIApplication.sharedApplication.connectedScenes){
            if(![scene isKindOfClass:UIWindowScene.class])continue;
            for(UIWindow *win in ((UIWindowScene *)scene).windows){
                if(![NSStringFromClass(win.class) containsString:@"SystemAperture"])continue;
                NSMutableArray<UIView *> *queue=[NSMutableArray arrayWithObject:win];NSUInteger cursor=0;
                while(cursor<queue.count && cursor<240){
                    UIView *node=queue[cursor++];
                    if(diStarExactHost371(node)){diStarHost371(node);continue;}
                    if(queue.count<240)[queue addObjectsFromArray:node.subviews];
                }
            }
        }
    }
    for(UIView *host in diStarHosts371.allObjects)diStarHost371(host);
}
