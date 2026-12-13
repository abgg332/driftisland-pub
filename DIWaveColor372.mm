// MRUWaveColor 1.0.1 native renderer reconstruction, audited in wave-reference-audit.
// Hooks ONLY MRUWaveformView. Never imports the old generic background cleaner.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <substrate.h>
#import <math.h>
#import <string.h>
#import <unistd.h>
#import "wavecolor/Shared/MRWRPreferences.h"

static NSDictionary *diWC372Prefs;
static NSHashTable<UIView *> *diWC372Views;
static char diWC372RendererKey;
static BOOL diWC372Installed;
static NSString *diWC372RuntimePath(void) {
    return [MRWRResolvedPreferencesPath().stringByDeletingLastPathComponent
        stringByAppendingPathComponent:@"org.local.mruwavecolorrebuild.runtime.plist"];
}
static void diWC372Report(NSString *state, NSUInteger count) {
    static CFTimeInterval last;
    static NSString *previous;
    CFTimeInterval now = CACurrentMediaTime();
    if ([previous isEqual:state] && now-last < 10) return;
    previous = state; last = now;
    // Keep the existing color-page status contract; rendererVersion identifies this implementation.
    [@{@"version":@"0.4.0", @"rendererVersion":@"372-native-1.0.1",
        @"state":state, @"updatedAt":[NSDate date], @"pid":@(getpid()),
        @"process":NSProcessInfo.processInfo.processName ?: @"unknown",
        @"hookedClasses":diWC372Installed ? @[@"MRUWaveformView"] : @[],
        @"sourceCount":@(count), @"mode":diWC372Prefs[@"colorMode"] ?: @"solid"}
        writeToFile:diWC372RuntimePath() atomically:YES];
}
static BOOL diWC372Enabled(void) { return [diWC372Prefs[@"enabled"] boolValue]; }
static CGFloat diWC372Offset(NSString *key) {
    id v = diWC372Prefs[key];
    double n = [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0;
    return isfinite(n) ? MAX(-1000.0, MIN(1000.0, n)) : 0;
}
// Only selectors actually present in the supplied native binary are queried.
static id diWC372Get(id object, const char *name) {
    if (!object) return nil;
    SEL sel = sel_registerName(name);
    Method m = class_getInstanceMethod(object_getClass(object), sel);
    char t[32] = {};
    if (!m || method_getNumberOfArguments(m) != 2) return nil;
    method_getReturnType(m, t, sizeof(t));
    if (t[0] != '@') return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(object, sel); }
    @catch (__unused NSException *e) { return nil; }
}
static BOOL diWC372Under(CALayer *layer, CALayer *root) {
    for (CALayer *l=layer; l; l=l.superlayer) if (l==root) return YES;
    return NO;
}
static UIView *diWC372Bars(UIView *wave) {
    id value = diWC372Get(wave, "barsView");
    return [value isKindOfClass:UIView.class] && value != wave &&
        diWC372Under(((UIView *)value).layer, wave.layer) ? value : nil;
}
// Default backing removal is independent from the optional color toggle.
static void diWC372ClearBacking(UIView *wave) {
    UIView *bars=diWC372Bars(wave);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    wave.backgroundColor=UIColor.clearColor; wave.opaque=NO;
    bars.backgroundColor=UIColor.clearColor; bars.opaque=NO;
    for (NSString *key in @[@"artworkLayer",@"artworkDimLayer",@"artworkLightenLayer",@"fallbackLayer",@"contentLayer"]) {
        id object=diWC372Get(wave,key.UTF8String);
        if ([object isKindOfClass:CALayer.class] && object!=bars.layer &&
            diWC372Under(object,wave.layer)) {
            [(CALayer *)object setBackgroundColor:UIColor.clearColor.CGColor];
            [(CALayer *)object setOpaque:NO];
        }
    }
    [CATransaction commit];
}
static NSArray *diWC372ArtworkColors(id image) {
    if (!image || image == NSNull.null || CFGetTypeID((__bridge CFTypeRef)image) != CGImageGetTypeID()) return nil;
    uint8_t pixels[16] = {};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    if (!space) return nil;
    // Exactly the reference's 2 x 2 RGBA sampling (bitmapInfo 0x4001).
    CGContextRef ctx = CGBitmapContextCreate(pixels,2,2,8,8,space,
        kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return nil;
    CGContextSetInterpolationQuality(ctx,kCGInterpolationLow);
    CGContextDrawImage(ctx,CGRectMake(0,0,2,2),(__bridge CGImageRef)image);
    CGContextRelease(ctx);
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:4];
    for (int i=0;i<4;i++) [colors addObject:[UIColor colorWithRed:pixels[4*i]/255.0
        green:pixels[4*i+1]/255.0 blue:pixels[4*i+2]/255.0 alpha:1]];
    return colors;
}

@interface DIWC372LayerState : NSObject
@property(nonatomic,weak) CALayer *layer;
@property(nonatomic) BOOL hidden;
@property(nonatomic) float opacity;
@property(nonatomic,strong) id background;
- (instancetype)initWithLayer:(CALayer *)layer;
- (void)restore;
@end
@implementation DIWC372LayerState
- (instancetype)initWithLayer:(CALayer *)layer {
    if ((self=[super init])) { _layer=layer; _hidden=layer.hidden; _opacity=layer.opacity;
        _background=layer.backgroundColor ? (__bridge id)layer.backgroundColor : nil; }
    return self;
}
- (void)restore {
    CALayer *l=self.layer; l.hidden=self.hidden; l.opacity=self.opacity;
    l.backgroundColor=(__bridge CGColorRef)self.background;
}
@end
@class DIWC372Renderer;
@interface DIWC372DisplayProxy : NSObject
@property(nonatomic,weak) DIWC372Renderer *renderer;
- (void)tick:(CADisplayLink *)link;
@end
@interface DIWC372Renderer : NSObject
@property(nonatomic,weak) UIView *wave;
@property(nonatomic,weak) UIView *bars;
@property(nonatomic,strong) CAGradientLayer *paint;
@property(nonatomic,strong) CALayer *barMask;
@property(nonatomic,strong) CADisplayLink *link;
@property(nonatomic,strong) NSMapTable<CALayer *, DIWC372LayerState *> *states;
@property(nonatomic,strong) id artwork;
@property(nonatomic,copy) NSArray *artworkColors;
@property(nonatomic,strong) UIColor *waveBackground;
@property(nonatomic,strong) UIColor *barsBackground;
@property(nonatomic) BOOL waveOpaque, barsOpaque, capturedViews, busy;
- (void)apply;
- (void)stop;
@end
@implementation DIWC372DisplayProxy
- (void)tick:(CADisplayLink *)link {
    DIWC372Renderer *r=self.renderer;
    if (r) [r apply]; else [link invalidate];
}
@end
@implementation DIWC372Renderer
- (instancetype)init {
    if ((self=[super init])) {
        _paint=[CAGradientLayer layer]; _paint.name=@"DIWaveColor372.NativePaint";
        _paint.masksToBounds=NO;
        _barMask=[CALayer layer]; _barMask.masksToBounds=NO;
        _paint.mask=_barMask;
        _states=[NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}
- (void)remember:(CALayer *)layer {
    if (layer && ![self.states objectForKey:layer])
        [self.states setObject:[[DIWC372LayerState alloc] initWithLayer:layer] forKey:layer];
}
- (void)restore {
    [self.paint removeFromSuperlayer];
    for (DIWC372LayerState *s in self.states.objectEnumerator) [s restore];
    [self.states removeAllObjects];
    if (self.capturedViews) {
        self.wave.backgroundColor=self.waveBackground; self.wave.opaque=self.waveOpaque;
        self.bars.backgroundColor=self.barsBackground; self.bars.opaque=self.barsOpaque;
        self.capturedViews=NO;
    }
}
- (void)stop {
    [self.link invalidate]; self.link=nil;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    [self restore]; diWC372ClearBacking(self.wave); [CATransaction commit];
}
- (void)dealloc { [_link invalidate]; }
- (void)apply {
    if (self.busy) return;
    UIView *wave=self.wave, *bars=self.bars;
    if (!wave || !bars || !wave.window || !diWC372Enabled()) { [self stop]; return; }
    self.busy=YES;
    NSArray<CALayer *> *all=[bars.layer.sublayers copy];
    NSMutableArray<CALayer *> *sources=[NSMutableArray array];
    // Reference tick: direct barsView.layer.sublayers, excluding its own paint.
    // No guessed class names, bar count, width tests, recursive leaves, or synthetic FFT.
    for (CALayer *l in all) if (l != self.paint) [sources addObject:l];
    CGRect bounds=bars.bounds;
    if (!sources.count || !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width <= 0 || bounds.size.height <= 0) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        [self restore]; diWC372ClearBacking(self.wave); [CATransaction commit];
        diWC372Report(@"hooked",sources.count); self.busy=NO; return;
    }
    if (!self.link) {
        DIWC372DisplayProxy *proxy=[DIWC372DisplayProxy new]; proxy.renderer=self;
        self.link=[CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
        [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (!self.capturedViews) {
        self.waveBackground=wave.backgroundColor; self.waveOpaque=wave.opaque;
        self.barsBackground=bars.backgroundColor; self.barsOpaque=bars.opaque;
        self.capturedViews=YES;
    }
    [self remember:wave.layer]; [self remember:bars.layer];
    wave.backgroundColor=UIColor.clearColor; wave.opaque=NO;
    bars.backgroundColor=UIColor.clearColor; bars.opaque=NO;
    // Ownership gate is essential: these getters belong to THIS waveform only.
    // Never traverse its superviews or change their mask/clipping/cornerRadius.
    for (NSString *key in @[@"artworkLayer",@"artworkDimLayer",@"artworkLightenLayer",@"fallbackLayer",@"contentLayer"]) {
        id obj=diWC372Get(wave,key.UTF8String);
        if (![obj isKindOfClass:CALayer.class]) continue;
        CALayer *l=obj;
        if (l==wave.layer || l==bars.layer || l==self.paint ||
            !diWC372Under(l,wave.layer) || diWC372Under(bars.layer,l)) continue;
        [self remember:l]; l.hidden=YES; l.opacity=0;
    }
    NSString *mode=diWC372Prefs[@"colorMode"];
    NSArray *colors;
    if ([mode isEqual:@"solid"]) {
        UIColor *c=MRWRColorFromHex(diWC372Prefs[@"waveColor"],UIColor.systemBlueColor);
        colors=@[c,c];
    } else {
        colors=@[MRWRColorFromHex(diWC372Prefs[@"gradientColor1"],UIColor.systemRedColor),
            MRWRColorFromHex(diWC372Prefs[@"gradientColor2"],UIColor.systemOrangeColor),
            MRWRColorFromHex(diWC372Prefs[@"gradientColor3"],UIColor.systemGreenColor),
            MRWRColorFromHex(diWC372Prefs[@"gradientColor4"],UIColor.systemBlueColor)];
        if ([mode isEqual:@"artwork"]) {
            id a=diWC372Get(wave,"artworkLayer");
            id image=[a isKindOfClass:CALayer.class] ? ((CALayer *)a).contents : nil;
            if (image != self.artwork) {
                self.artwork=image; self.artworkColors=diWC372ArtworkColors(image);
            }
            // Keep coloring even with no artwork (reference instead outputs clear colors).
            if (self.artworkColors.count==4) colors=self.artworkColors;
        }
    }
    NSMutableArray *cg=[NSMutableArray arrayWithCapacity:colors.count];
    for (UIColor *c in colors) [cg addObject:(__bridge id)c.CGColor];
    self.paint.colors=cg;
    NSInteger d=[diWC372Prefs[@"gradientDirection"] integerValue];
    self.paint.startPoint=d==1 ? CGPointMake(.5,0) : d==2 ? CGPointZero : CGPointMake(0,.5);
    self.paint.endPoint=d==1 ? CGPointMake(.5,1) : d==2 ? CGPointMake(1,1) : CGPointMake(1,.5);
    // Point offsets move only the native-wave output; album geometry is untouched.
    self.paint.frame=CGRectOffset(bounds,diWC372Offset(@"waveOffsetX"),diWC372Offset(@"waveOffsetY"));
    self.barMask.frame=self.paint.bounds;
    while (self.barMask.sublayers.count < sources.count) {
        CALayer *m=[CALayer layer]; m.backgroundColor=UIColor.whiteColor.CGColor;
        [self.barMask addSublayer:m];
    }
    while (self.barMask.sublayers.count > sources.count) [self.barMask.sublayers.lastObject removeFromSuperlayer];
    NSArray<CALayer *> *copies=self.barMask.sublayers;
    for (NSUInteger i=0;i<sources.count;i++) {
        CALayer *source=sources[i], *live=source.presentationLayer ?: source, *copy=copies[i];
        CGRect frame=live.frame;
        // Preserve original bounds coordinates when the container has a nonzero origin.
        frame.origin.x-=bounds.origin.x; frame.origin.y-=bounds.origin.y;
        copy.frame=frame; copy.cornerRadius=live.cornerRadius;
        copy.backgroundColor=UIColor.whiteColor.CGColor;
        [self remember:source]; source.opacity=0;
        // Do not remove animations, change source bounds, transform, mask, or contents.
    }
    if (self.paint.superlayer != bars.layer) [bars.layer addSublayer:self.paint];
    [CATransaction commit];
    diWC372Report(@"applied",sources.count); self.busy=NO;
}
@end

static void diWC372Refresh(UIView *wave) {
    if (!NSThread.isMainThread || ![wave isKindOfClass:UIView.class]) return;
    [diWC372Views addObject:wave];
    diWC372ClearBacking(wave);
    DIWC372Renderer *r=objc_getAssociatedObject(wave,&diWC372RendererKey);
    UIView *bars=diWC372Bars(wave);
    if (!diWC372Enabled() || !wave.window || !bars) { [r stop]; return; }
    if (r && r.bars != bars) { [r stop]; r=nil; }
    if (!r) {
        r=[DIWC372Renderer new]; r.wave=wave; r.bars=bars;
        objc_setAssociatedObject(wave,&diWC372RendererKey,r,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [r apply];
}
static void (*diWC372Original[4])(id,SEL);
static void diWC372Move(id s,SEL c) { diWC372Original[0](s,c); diWC372Refresh(s); }
static void diWC372Layout(id s,SEL c) { diWC372Original[1](s,c); diWC372Refresh(s); }
static void diWC372Layers(id s,SEL c) { diWC372Original[2](s,c); diWC372Refresh(s); }
static void diWC372Style(id s,SEL c) { diWC372Original[3](s,c); diWC372Refresh(s); }
static void diWC372Install(void) {
    if (diWC372Installed || NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<16) return;
    Class cls=NSClassFromString(@"MRUWaveformView");
    if (!cls || ![cls isSubclassOfClass:UIView.class]) return;
    Method getter=class_getInstanceMethod(cls,sel_registerName("barsView"));
    char t[32]={};
    if (!getter || method_getNumberOfArguments(getter)!=2) return;
    method_getReturnType(getter,t,sizeof(t)); if (t[0]!='@') return;
    const char *names[]={"didMoveToWindow","layoutSubviews","updateLayers","updateVisualStyle"};
    IMP funcs[]={(IMP)diWC372Move,(IMP)diWC372Layout,(IMP)diWC372Layers,(IMP)diWC372Style};
    for (int i=0;i<4;i++) {
        SEL sel=sel_registerName(names[i]); Method m=class_getInstanceMethod(cls,sel);
        if (!m || method_getNumberOfArguments(m)!=2) continue;
        method_getReturnType(m,t,sizeof(t)); if (t[0]!='v') continue;
        MSHookMessageEx(cls,sel,funcs[i],(IMP *)&diWC372Original[i]);
    }
    diWC372Installed=YES; diWC372Report(@"hooked",0);
}
static void diWC372Read(void) {
    NSMutableDictionary *p=[MRWRReadPreferences() mutableCopy];
    NSDictionary *disk=[NSDictionary dictionaryWithContentsOfFile:MRWRResolvedPreferencesPath()];
    for (NSString *key in @[@"waveOffsetX",@"waveOffsetY"]) {
        id v=disk[key];
        if (!v) v=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
            (__bridge CFStringRef)MRWRPreferencesDomain));
        p[key]=v ?: @0;
    }
    diWC372Prefs=[p copy];
}
static void diWC372Changed(CFNotificationCenterRef c,void *o,CFStringRef n,const void *obj,CFDictionaryRef info) {
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    dispatch_async(dispatch_get_main_queue(),^{
        diWC372Read(); diWC372Install();
        for (UIView *wave in diWC372Views.allObjects) diWC372Refresh(wave);
    });
}
static void diWC372ImageAdded(const struct mach_header *h,intptr_t slide) {
    (void)h; (void)slide;
    dispatch_async(dispatch_get_main_queue(),^{ diWC372Install(); });
}
__attribute__((constructor)) static void diWC372Start(void) {
    NSString *process = NSProcessInfo.processInfo.processName;
    if (![process isEqualToString:@"SpringBoard"] && ![process isEqualToString:@"MediaRemoteUI"]) return;
    dispatch_async(dispatch_get_main_queue(),^{
        diWC372Views=[NSHashTable weakObjectsHashTable]; diWC372Read();
        diWC372Report(@"loaded",0); diWC372Install();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,
            diWC372Changed,(__bridge CFStringRef)MRWRPreferencesNotification,NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        _dyld_register_func_for_add_image(diWC372ImageAdded);
    });
}
