// Native waveform color hook. This implementation intentionally does not depend
// on a cover image being available, or on the private Preferences list loader.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <substrate.h>
#import <math.h>
#import <unistd.h>
#import <stdlib.h>
#import "Shared/MRWRPreferences.h"

static NSDictionary *gPreferences;
static NSHashTable<UIView *> *gWaveViews;
static NSMutableSet<NSString *> *gHookedClasses;
static NSMutableDictionary *gRuntime;
static char kRendererKey;
static char kMRWRGiveUpKey;   /* 3.1.86: 该波形连续画不出东西就永久放手, 保留原生 */
static int gInstallQueued;

static BOOL MRWREnabled(void) {
    id value = gPreferences[@"enabled"];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : YES;
}

static NSString *MRWRRuntimePath(void) {
    return [[MRWRResolvedPreferencesPath() stringByDeletingLastPathComponent]
            stringByAppendingPathComponent:@"org.local.mruwavecolorrebuild.runtime.plist"];
}

// Written only after concrete lifecycle events, and at most every ten seconds
// while rendering. Settings can distinguish injection from an actual color pass.
static void MRWRReport(NSString *state, NSDictionary *extra) {
    if (!NSThread.isMainThread) return;
    static NSMutableDictionary<NSString *, NSDate *> *reportTimes;
    if (!reportTimes) reportTimes = [NSMutableDictionary dictionary];
    NSString *fingerprint = [NSString stringWithFormat:@"%@/%@/%@/%@/%@", state,
                             extra[@"result"], extra[@"waveClass"], extra[@"sourceCount"], extra[@"mode"]];
    NSDate *eventTime = [NSDate date];
    NSDate *previousTime = reportTimes[fingerprint];
    if (previousTime && [eventTime timeIntervalSinceDate:previousTime] < 10) return;
    if (reportTimes.count > 64) [reportTimes removeAllObjects];
    reportTimes[fingerprint] = eventTime;
    if (!gRuntime) gRuntime = [NSMutableDictionary dictionary];
    gRuntime[@"version"] = @"0.4.0"; // Preserve the supplied prefs status schema.
    gRuntime[@"runtimeAdapter"] = @"DriftIsland-native-wavecolor-16-17";
    gRuntime[@"nativeGeometryOnly"] = @YES;
    gRuntime[@"backgroundAlwaysTransparent"] = @YES;
    gRuntime[@"osMajor"] = @(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion);
    gRuntime[@"state"] = state;
    gRuntime[@"updatedAt"] = [NSDate date];
    gRuntime[@"process"] = NSProcessInfo.processInfo.processName ?: @"unknown";
    gRuntime[@"pid"] = @(getpid());
    gRuntime[@"bundle"] = NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
    gRuntime[@"hookedClasses"] = gHookedClasses.allObjects ?: @[];
    if (extra) [gRuntime addEntriesFromDictionary:extra];
    NSString *destination = MRWRRuntimePath();
    NSDictionary *persisted = [NSDictionary dictionaryWithContentsOfFile:destination];
    id savedProcesses = persisted[@"processStates"];
    NSMutableDictionary *processes = [savedProcesses isKindOfClass:NSDictionary.class]
                                  ? [savedProcesses mutableCopy] : [NSMutableDictionary dictionary];
    NSDate *now = [NSDate date];
    for (NSString *key in processes.allKeys) {
        NSDictionary *record = processes[key];
        NSDate *date = [record isKindOfClass:NSDictionary.class] ? record[@"updatedAt"] : nil;
        if (![date isKindOfClass:NSDate.class] || ![record[@"state"] isKindOfClass:NSString.class] ||
            [now timeIntervalSinceDate:date] > 120 ||
            ![record[@"version"] isEqual:@"0.4.0"]) [processes removeObjectForKey:key];
    }
    processes[[@(getpid()) stringValue]] = [gRuntime copy];
    NSDictionary *rank = @{@"loaded": @1, @"hooked": @2, @"applied": @3};
    NSDictionary *best = gRuntime;
    for (NSDictionary *record in processes.allValues) {
        NSInteger priority = [rank[record[@"state"]] integerValue];
        NSInteger previous = [rank[best[@"state"]] integerValue];
        if (priority > previous || (priority == previous &&
            [record[@"updatedAt"] compare:best[@"updatedAt"]] == NSOrderedDescending)) best = record;
    }
    NSMutableDictionary *summary = [best mutableCopy];
    summary[@"processStates"] = processes;
    [NSFileManager.defaultManager createDirectoryAtPath:destination.stringByDeletingLastPathComponent
                           withIntermediateDirectories:YES attributes:nil error:NULL];
    [summary writeToFile:destination atomically:YES];
}

// A private getter is called only if the runtime confirms a no-argument object
// return. Sending a selector with an unverified ABI can corrupt register state.
static id MRWRObjectGetter(id object, const char *name) {
    if (!object) return nil;
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(object_getClass(object), selector);
    if (!method || method_getNumberOfArguments(method) != 2) return nil;
    char result[32] = {0};
    method_getReturnType(method, result, sizeof(result));
    if (result[0] != '@') return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(object, selector); }
    @catch (__unused NSException *exception) { return nil; }
}

static id MRWRObjectIvar(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || type[0] != '@') return nil;
    return object_getIvar(object, ivar);
}

static NSArray<CALayer *> *MRWRExplicitBars(UIView *wave);
static BOOL MRWRIsAncestor(CALayer *ancestor, CALayer *layer);

static CALayer *MRWRBarsLayer(UIView *wave) {
    for (NSString *name in @[@"barsView", @"_barsView", @"barsContainerView", @"_barsContainerView", @"barsLayer", @"_barsLayer"]) {
        id object = MRWRObjectGetter(wave, name.UTF8String);
        if (!object && [name hasPrefix:@"_"]) object = MRWRObjectIvar(wave, name.UTF8String);
        CALayer *layer = [object isKindOfClass:UIView.class] ? [(UIView *)object layer]
                       : [object isKindOfClass:CALayer.class] ? object : nil;
        if (layer && layer != wave.layer && MRWRIsAncestor(wave.layer, layer)) return layer;
    }
    // iOS 16 compatibility: a verified native bars collection can be sufficient
    // without a separate container. wave.layer is ONLY a coordinate reference;
    // the renderer must never recursively scan it for candidate bars.
    return MRWRExplicitBars(wave).count >= 2 ? wave.layer : nil;
}

static BOOL MRWRIsAncestor(CALayer *ancestor, CALayer *layer) {
    for (CALayer *current = layer; current; current = current.superlayer) {
        if (ancestor == current) return YES;
    }
    return NO;
}

#import "Core/MRWRTransparentBackground.h"

static BOOL MRWRFiniteRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
           isfinite(rect.size.width) && isfinite(rect.size.height) &&
           rect.size.width > 0.05 && rect.size.height > 0.05;
}

// Visibility checks inspect the waveform/ancestors, never bar opacity: those
// native source layers are deliberately suppressed after taking their geometry.
static BOOL MRWRWaveVisible(UIView *wave) {
    UIWindow *window = wave.window;
    if (!window || !MRWRFiniteRect(wave.bounds)) return NO;
    for (UIView *view = wave; view; view = view.superview) {
        if (view.hidden || view.alpha <= 0.01 || view.layer.hidden || view.layer.opacity <= 0.01) return NO;
    }
    CGRect inWindow = [wave convertRect:wave.bounds toView:window];
    return MRWRFiniteRect(inWindow) && CGRectIntersectsRect(inWindow, window.bounds);
}

static void MRWRRefresh(UIView *wave);

static NSArray<UIColor *> *MRWRConfiguredColors(void) {
    return @[
        MRWRColorFromHex(gPreferences[@"gradientColor1"], UIColor.systemRedColor),
        MRWRColorFromHex(gPreferences[@"gradientColor2"], UIColor.systemOrangeColor),
        MRWRColorFromHex(gPreferences[@"gradientColor3"], UIColor.systemGreenColor),
        MRWRColorFromHex(gPreferences[@"gradientColor4"], UIColor.systemBlueColor)
    ];
}

static NSArray<CALayer *> *MRWRExplicitBars(UIView *wave) {
    id objects = MRWRObjectGetter(wave, "bars");
    if (![objects isKindOfClass:NSArray.class]) objects = MRWRObjectIvar(wave, "_bars");
    if (![objects isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<CALayer *> *layers = [NSMutableArray array];
    for (id object in (NSArray *)objects) {
        CALayer *layer = [object isKindOfClass:UIView.class] ? [(UIView *)object layer]
                        : [object isKindOfClass:CALayer.class] ? object : nil;
        if (layer && layer != wave.layer && MRWRIsAncestor(wave.layer, layer) &&
            ![layers containsObject:layer]) [layers addObject:layer];
        if (layers.count >= 256) break;
    }
    return layers;
}

static NSArray<UIColor *> *MRWRSampleArtwork(id artwork) {
    if (!artwork || artwork == NSNull.null) return nil;
    if (CFGetTypeID((__bridge CFTypeRef)artwork) != CGImageGetTypeID()) return nil;
    uint8_t bytes[16] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    if (!space) return nil;
    CGContextRef context = CGBitmapContextCreate(bytes, 2, 2, 8, 8, space,
                          kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextSetInterpolationQuality(context, kCGInterpolationLow);
    CGContextDrawImage(context, CGRectMake(0, 0, 2, 2), (__bridge CGImageRef)artwork);
    CGContextRelease(context);
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < 4; i++) {
        const uint8_t *pixel = bytes + i * 4;
        [colors addObject:[UIColor colorWithRed:pixel[0] / 255.0 green:pixel[1] / 255.0
                                          blue:pixel[2] / 255.0 alpha:1]];
    }
    return colors;
}

@interface MRWRLayerSnapshot : NSObject
@property(nonatomic, weak) CALayer *layer;
@property(nonatomic) float opacity;
@end
@implementation MRWRLayerSnapshot
@end

@class MRWRWaveRenderer;
@interface MRWRDisplayProxy : NSObject
@property(nonatomic, weak) MRWRWaveRenderer *renderer;
- (void)tick:(CADisplayLink *)link;
@end

@interface MRWRWaveRenderer : NSObject
@property(nonatomic, weak) UIView *wave;
@property(nonatomic, weak) CALayer *bars;
@property(nonatomic, strong) CAGradientLayer *overlay;
@property(nonatomic, strong) CAGradientLayer *flowLayer;   /* 3.2.25: 流光渐变色带 */
@property(nonatomic, strong) CAShapeLayer *mask;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) NSMapTable<CALayer *, MRWRLayerSnapshot *> *snapshots;
@property(nonatomic, strong) id lastArtwork;
@property(nonatomic, copy) NSArray<UIColor *> *artworkColors;
@property(nonatomic) BOOL active, updating, reportedNoBars, visibilityCheckQueued;
@property(nonatomic) CFTimeInterval lastReport;
@property(nonatomic) NSInteger failStreak;   /* 3.1.86: 连续失败计数, 兜底放回原生波形 */
- (instancetype)initWithWave:(UIView *)wave bars:(CALayer *)bars;
- (void)waitForVisibility;
- (void)pauseForVisibility;
- (void)start;
- (void)stop;
- (void)clearOverlay;
- (void)tick:(CADisplayLink *)link;
@end

@implementation MRWRDisplayProxy
- (void)tick:(CADisplayLink *)link {
    MRWRWaveRenderer *renderer = self.renderer;
    if (renderer) [renderer tick:link];
    else [link invalidate];
}
@end

// Search only within the confirmed private bars container. Real bars may be
// direct CALayers or layers owned by a collection of small subviews.
static void MRWRCollectBarLeaves(CALayer *parent, CALayer *overlay, CGSize size,
                                NSUInteger depth, NSMutableArray<CALayer *> *result) {
    if (depth > 5 || result.count >= 256) return;
    for (CALayer *child in [parent.sublayers copy]) {
        if (child == overlay) continue;
        if (child.sublayers.count) {
            MRWRCollectBarLeaves(child, overlay, size, depth + 1, result);
            continue;
        }
        CGRect frame = child.frame;
        CGFloat maxWidth = MAX(16.0, size.width * 0.28);
        if (!MRWRFiniteRect(frame) || frame.size.width > maxWidth ||
            frame.size.height > MAX(48.0, size.height * 2.0) || child.contents) continue;
        if ([child isKindOfClass:CAShapeLayer.class] && ![(CAShapeLayer *)child path]) continue;
        [result addObject:child];
    }
}

@implementation MRWRWaveRenderer
- (instancetype)initWithWave:(UIView *)wave bars:(CALayer *)bars {
    if (!(self = [super init])) return nil;
    _wave = wave;
    _bars = bars;
    _overlay = [CAGradientLayer layer];
    _overlay.name = @"MRWRWaveColorOverlay";
    _overlay.masksToBounds = NO;
    _overlay.zPosition = 1000;
    _mask = [CAShapeLayer layer];
    _mask.fillColor = UIColor.whiteColor.CGColor;
    _overlay.mask = _mask;
    _snapshots = [NSMapTable weakToStrongObjectsMapTable];
    _active = YES;
    return self;
}

- (void)waitForVisibility {
    if (!self.active || self.visibilityCheckQueued || !self.wave.window) return;
    self.visibilityCheckQueued = YES;
    __weak MRWRWaveRenderer *weakSelf = self;
    // No per-frame work while an attached ancestor is hidden. This also resumes
    // after ancestor visibility changes that do not cause waveform layout.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        MRWRWaveRenderer *renderer = weakSelf;
        if (!renderer) return;
        renderer.visibilityCheckQueued = NO;
        if (!renderer.active) return;
        if (!renderer.wave.window || !MRWREnabled()) { [renderer stop]; return; }
        if (MRWRWaveVisible(renderer.wave)) MRWRRefresh(renderer.wave);
        else [renderer waitForVisibility];
    });
}

- (void)pauseForVisibility {
    [self.displayLink invalidate];
    self.displayLink = nil;
    [self clearOverlay];
    [self waitForVisibility];
}

- (void)start {
    if (!self.active || self.displayLink) return;
    if (!MRWRWaveVisible(self.wave)) { [self waitForVisibility]; return; }
    MRWRDisplayProxy *proxy = [MRWRDisplayProxy new];
    proxy.renderer = self;
    self.displayLink = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
    /* 3.1.86: 30fps 足够(波形本身也就这个刷新感), 把主线程让一半给律动/动画 ——
       519: "控制中心律动不是实时了, 一直一个样子在跳", 就是这里 60fps 每帧重建
       mask path 抢主线程导致的。 */
    self.displayLink.preferredFramesPerSecond = 30;
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)restoreLayer:(CALayer *)layer {
    MRWRLayerSnapshot *snapshot = [self.snapshots objectForKey:layer];
    if (!snapshot) return;
    layer.opacity = snapshot.opacity;
    [self.snapshots removeObjectForKey:layer];
}

- (void)suppressLayer:(CALayer *)layer {
    if (!layer || layer == self.wave.layer || layer == self.overlay) return;
    if (![self.snapshots objectForKey:layer]) {
        MRWRLayerSnapshot *snapshot = [MRWRLayerSnapshot new];
        snapshot.layer = layer;
        snapshot.opacity = layer.opacity;
        [self.snapshots setObject:snapshot forKey:layer];
    }
    layer.opacity = 0;
}

- (void)clearOverlay {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (self.flowLayer.superlayer == self.overlay) [self.flowLayer removeFromSuperlayer];
    [self.overlay removeFromSuperlayer];
    for (MRWRLayerSnapshot *snapshot in self.snapshots.objectEnumerator) {
        snapshot.layer.opacity = snapshot.opacity;
    }
    [self.snapshots removeAllObjects];
    self.mask.path = NULL;
    [CATransaction commit];
}

/* 3.1.86: 连续 ~3 秒拿不到可画几何就彻底放手, 把原生波形放回来。
   宁可没有自定义颜色, 也不能让"频谱消失"变成一个不可恢复的状态。 */
- (void)noteFailureWithWave:(UIView *)wave {
    if (!wave) return;
    if (++self.failStreak < 90) return;
    self.failStreak = 0;
    [self stop];
    objc_setAssociatedObject(wave, &kMRWRGiveUpKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSLog(@"[MRUWaveColorRebuild] give up on %@ — keep native waveform", NSStringFromClass(wave.class));
    MRWRReport(@"hooked", @{@"result": @"gaveUpKeepNative",
                            @"waveClass": NSStringFromClass(wave.class)});
}

- (void)stop {
    if (!self.active) return;
    self.active = NO;
    self.failStreak = 0;
    [self.displayLink invalidate];
    self.displayLink = nil;
    [self clearOverlay];
}

- (void)tick:(CADisplayLink *)link {
    (void)link;
    if (!self.active || self.updating) return;
    UIView *wave = self.wave;
    CALayer *bars = self.bars;
    MRWRApplyTransparentBackground(wave);
    /* 3.2.78: iOS17 原生波形黑底 —— 不等 hook 是否命中, 渲染器每帧自己把波形根层/柱子容器的
       背景清成透明(只动根层和 bars 容器, 不碰 contentLayer/artworkLayer 等内容层)。 */
    if (wave && NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (wave.opaque) wave.opaque = NO;
        if (wave.backgroundColor) wave.backgroundColor = UIColor.clearColor;
        if (wave.layer.backgroundColor) wave.layer.backgroundColor = UIColor.clearColor.CGColor;
        if (bars && bars != wave.layer) {
            if (bars.opaque) bars.opaque = NO;
            if (bars.backgroundColor) bars.backgroundColor = UIColor.clearColor.CGColor;
        }
        [CATransaction commit];
    }
    if (!wave || !bars || !wave.window || !MRWREnabled()) { [self stop]; return; }
    if (!MRWRWaveVisible(wave)) { [self pauseForVisibility]; return; }
    self.updating = YES;
    NSMutableArray<CALayer *> *sources = [MRWRExplicitBars(wave) mutableCopy];
    if (sources.count < 2) {
        [sources removeAllObjects];
        // wave.layer in the direct-bars path is a coordinate reference only.
        // If private bars disappear, leave native rendering untouched.
        if (bars != wave.layer && MRWRIsAncestor(wave.layer, bars))
            MRWRCollectBarLeaves(bars, self.overlay, bars.bounds.size, 0, sources);
    }
    if (sources.count < 2 || !MRWRFiniteRect(wave.bounds)) {
        [self clearOverlay];
        [self noteFailureWithWave:wave];
        if (!self.reportedNoBars) {
            self.reportedNoBars = YES;
            NSLog(@"[MRUWaveColorRebuild] %@ found %@, waiting for animated bar layers (%lu)",
                  NSStringFromClass(wave.class), NSStringFromClass(bars.class), (unsigned long)sources.count);
            MRWRReport(@"hooked", @{@"result": @"waitingForBars", @"sourceCount": @(sources.count),
                                     @"waveClass": NSStringFromClass(wave.class)});
        }
        self.updating = NO;
        return;
    }

    NSString *mode = [gPreferences[@"colorMode"] isKindOfClass:NSString.class]
                   ? gPreferences[@"colorMode"] : @"solid";
    NSArray<UIColor *> *colors;
    if ([mode isEqualToString:@"solid"]) {
        UIColor *color = MRWRColorFromHex(gPreferences[@"waveColor"], UIColor.systemBlueColor);
        colors = @[color, color];
    } else {
        colors = MRWRConfiguredColors();
        if ([mode isEqualToString:@"artwork"]) {
            id image = MRWRObjectGetter(wave, "artworkImage");
            id artwork = [image isKindOfClass:UIImage.class] ? (__bridge id)[(UIImage *)image CGImage] : nil;
            if (!artwork) {
                id artworkLayer = MRWRObjectGetter(wave, "artworkLayer");
                artwork = [artworkLayer isKindOfClass:CALayer.class] ? [(CALayer *)artworkLayer contents] : nil;
            }
            if (artwork && artwork != self.lastArtwork) {
                NSArray *sample = MRWRSampleArtwork(artwork);
                if (sample.count == 4) { self.lastArtwork = artwork; self.artworkColors = sample; }
            }
            // A missing/unreadable cover falls back to configured colors.
            // It never turns an otherwise valid waveform transparent.
            if (artwork && artwork == self.lastArtwork && self.artworkColors.count == 4) {
                colors = self.artworkColors;
            }
        }
    }

    CALayer *waveLayer = wave.layer;
    CALayer *wavePresentation = waveLayer.presentationLayer;
    UIBezierPath *path = [UIBezierPath bezierPath];
    NSMutableArray<CALayer *> *visibleSources = [NSMutableArray arrayWithCapacity:sources.count];
    for (CALayer *source in sources) {
        CALayer *presentation = source.presentationLayer;
        CALayer *reference = presentation && wavePresentation ? presentation : source;
        CALayer *destination = presentation && wavePresentation ? wavePresentation : waveLayer;
        CGRect frame = [reference convertRect:reference.bounds toLayer:destination];
        frame.origin.x -= wave.bounds.origin.x;
        frame.origin.y -= wave.bounds.origin.y;
        if (!MRWRFiniteRect(frame) ||
            !CGRectIntersectsRect(frame, (CGRect){CGPointZero, wave.bounds.size})) continue;
        CGFloat radius = MIN(reference.cornerRadius, MIN(frame.size.width, frame.size.height) * 0.5);
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:radius]];
        [visibleSources addObject:source];
    }
    if (visibleSources.count < 2) {
        [self clearOverlay];
        [self noteFailureWithWave:wave];
        MRWRReport(@"hooked", @{@"result": @"waitingForVisibleBars",
                                 @"waveClass": NSStringFromClass(wave.class)});
        self.updating = NO;
        return;
    }
    self.failStreak = 0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.overlay.frame = wave.bounds;
    self.overlay.bounds = (CGRect){CGPointZero, wave.bounds.size};
    self.mask.frame = self.overlay.bounds;
    self.mask.path = path.CGPath;
    NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:colors.count];
    for (UIColor *color in colors) [cgColors addObject:(__bridge id)color.CGColor];
    id directionValue = gPreferences[@"gradientDirection"];
    NSInteger direction = [directionValue respondsToSelector:@selector(integerValue)] ? [directionValue integerValue] : 0;
    BOOL flow = [gPreferences[@"flowEnabled"] boolValue] && ![mode isEqualToString:@"solid"] && colors.count >= 2;
    if (!flow) {
        if (self.flowLayer.superlayer == self.overlay) [self.flowLayer removeFromSuperlayer];
        self.overlay.colors = cgColors;
        self.overlay.startPoint = direction == 1 ? CGPointMake(0.5, 0) : direction == 2 ? CGPointZero : CGPointMake(0, 0.5);
        self.overlay.endPoint = direction == 1 ? CGPointMake(0.5, 1) : direction == 2 ? CGPointMake(1, 1) : CGPointMake(1, 0.5);
    } else {
        /* 3.2.25: 流光显示 —— 用 2 倍尺寸的重复色带在 mask 内匀速平移, 一个周期位移正好
           一个 4 色循环, 首尾无缝衔接(只由渲染服务执行, 不占主线程)。 */
        self.overlay.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.clearColor.CGColor];
        self.overlay.startPoint = CGPointMake(0.0, 0.5);
        self.overlay.endPoint = CGPointMake(1.0, 0.5);
        if (!self.flowLayer) {
            CAGradientLayer *fl = [CAGradientLayer layer];
            fl.name = @"MRWRFlowBand";
            fl.masksToBounds = YES;
            self.flowLayer = fl;
        }
        CAGradientLayer *fl = self.flowLayer;
        if (fl.superlayer != self.overlay) [self.overlay addSublayer:fl];
        CGSize ws = wave.bounds.size;
        NSMutableArray *band = [NSMutableArray arrayWithCapacity:colors.count * 2 + 1];
        for (int k = 0; k < 2; k++) for (UIColor *c in colors) [band addObject:(__bridge id)c.CGColor];
        [band addObject:(__bridge id)((UIColor *)colors.firstObject).CGColor];
        fl.colors = band;
        NSMutableArray *locs = [NSMutableArray array];
        NSUInteger n = band.count;
        for (NSUInteger i = 0; i < n; i++) [locs addObject:@((double)i / (double)(n - 1))];
        fl.locations = locs;
        if (direction == 1) {
            fl.frame = CGRectMake(0, 0, ws.width, ws.height * 2.0);
            fl.startPoint = CGPointMake(0.5, 0.0); fl.endPoint = CGPointMake(0.5, 1.0);
            if (![fl animationForKey:@"MRWRFlowSpin"]) {
                CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
                a.fromValue = @(0.0); a.toValue = @(-ws.height);
                a.duration = 2.4; a.repeatCount = HUGE_VALF;
                a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
                [fl addAnimation:a forKey:@"MRWRFlowSpin"];
            }
        } else if (direction == 2) {
            fl.frame = CGRectMake(0, 0, ws.width * 2.0, ws.height * 2.0);
            fl.startPoint = CGPointMake(0.0, 0.0); fl.endPoint = CGPointMake(1.0, 1.0);
            if (![fl animationForKey:@"MRWRFlowSpinX"]) {
                CABasicAnimation *ax = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
                ax.fromValue = @(0.0); ax.toValue = @(-ws.width);
                ax.duration = 2.4; ax.repeatCount = HUGE_VALF;
                ax.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
                [fl addAnimation:ax forKey:@"MRWRFlowSpinX"];
                CABasicAnimation *ay = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
                ay.fromValue = @(0.0); ay.toValue = @(-ws.height);
                ay.duration = 2.4; ay.repeatCount = HUGE_VALF;
                ay.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
                [fl addAnimation:ay forKey:@"MRWRFlowSpinY"];
            }
        } else {
            fl.frame = CGRectMake(0, 0, ws.width * 2.0, ws.height);
            fl.startPoint = CGPointMake(0.0, 0.5); fl.endPoint = CGPointMake(1.0, 0.5);
            if (![fl animationForKey:@"MRWRFlowSpin"]) {
                CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
                a.fromValue = @(0.0); a.toValue = @(-ws.width);
                a.duration = 2.4; a.repeatCount = HUGE_VALF;
                a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
                [fl addAnimation:a forKey:@"MRWRFlowSpin"];
            }
        }
    }
    // Keep the overlay outside any native content/artwork masking hierarchy.
    if (self.overlay.superlayer != waveLayer) [waveLayer addSublayer:self.overlay];
    NSHashTable<CALayer *> *suppress = [NSHashTable weakObjectsHashTable];
    for (CALayer *source in visibleSources) [suppress addObject:source];
    /* 3.1.86: 只压制真正的柱子源层。
       以前顺手把 artworkLayer / artworkDimLayer / artworkLightenLayer / fallbackLayer /
       contentLayer 也 opacity=0 —— iOS17 上 contentLayer 是整块岛内容容器, 一压就
       "频谱没了、遮罩没了、素材也没了"(519 反馈)。画面里只该藏原生柱子的颜色,
       其它层由系统自己管。 */
    for (CALayer *old in self.snapshots.keyEnumerator.allObjects) {
        if (![suppress containsObject:old]) [self restoreLayer:old];
    }
    for (CALayer *layer in suppress) [self suppressLayer:layer];
    [CATransaction commit];
    CFTimeInterval now = CACurrentMediaTime();
    if (self.lastReport == 0 || now - self.lastReport >= 10) {
        self.lastReport = now;
        MRWRReport(@"applied", @{@"result": @"rendered", @"sourceCount": @(visibleSources.count),
                                @"waveClass": NSStringFromClass(wave.class), @"mode": mode,
                                @"barSource": bars == wave.layer ? @"explicitBars" : @"privateContainer"});
    }
    self.updating = NO;
}

- (void)dealloc { [self stop]; }
@end

static void MRWRRefresh(UIView *wave) {
    if (!wave) return;
    if (objc_getAssociatedObject(wave, &kMRWRGiveUpKey)) {
        MRWRWaveRenderer *r = objc_getAssociatedObject(wave, &kRendererKey);
        [r stop];
        return;
    }
    if (!NSThread.isMainThread) {
        __weak UIView *weakWave = wave;
        dispatch_async(dispatch_get_main_queue(), ^{ MRWRRefresh(weakWave); });
        return;
    }
    // Background removal is independent of successful bar discovery/rendering.
    MRWRApplyTransparentBackground(wave);
    [gWaveViews addObject:wave];
    MRWRWaveRenderer *renderer = objc_getAssociatedObject(wave, &kRendererKey);
    CALayer *bars = MRWRBarsLayer(wave);
    if (!MRWREnabled() || !wave.window || !bars) {
        [renderer stop];
        objc_setAssociatedObject(wave, &kRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (MRWREnabled() && wave.window && !bars) {
            MRWRReport(@"hooked", @{@"result": @"barsContainerUnavailable", @"waveClass": NSStringFromClass(wave.class)});
        }
        return;
    }
    if (!renderer || !renderer.active || renderer.bars != bars) {
        [renderer stop];
        renderer = [[MRWRWaveRenderer alloc] initWithWave:wave bars:bars];
        objc_setAssociatedObject(wave, &kRendererKey, renderer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [renderer start];
    [renderer tick:nil];
}

static BOOL MRWRHasOwnMethod(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) { found = YES; break; }
    }
    free(methods);
    return found;
}

static BOOL MRWRAncestorWasHooked(Class cls) {
    for (Class parent = class_getSuperclass(cls); parent; parent = class_getSuperclass(parent)) {
        if ([gHookedClasses containsObject:NSStringFromClass(parent)]) return YES;
    }
    return NO;
}

static void MRWRHookClass(Class cls) {
    NSString *name = NSStringFromClass(cls);
    if ([gHookedClasses containsObject:name]) return;
    BOOL ancestorHooked = MRWRAncestorWasHooked(cls);
    NSUInteger installed = 0;
    for (NSString *methodName in @[@"didMoveToWindow", @"layoutSubviews", @"updateLayers", @"updateVisualStyle", @"updateArtworkFilters"]) {
        SEL selector = NSSelectorFromString(methodName);
        Method method = class_getInstanceMethod(cls, selector);
        if (!method || method_getNumberOfArguments(method) != 2) continue;
        char returnType[16] = {0};
        method_getReturnType(method, returnType, sizeof(returnType));
        if (returnType[0] != 'v') continue;
        if (ancestorHooked && !MRWRHasOwnMethod(cls, selector)) continue;
        __block IMP original = NULL;
        IMP replacement = imp_implementationWithBlock(^(id object) {
            if (original) ((void (*)(id, SEL))original)(object, selector);
            MRWRRefresh(object);
        });
        MSHookMessageEx(cls, selector, replacement, &original);
        installed += 1;
    }
    if (installed || ancestorHooked) {
        [gHookedClasses addObject:name];
        NSLog(@"[MRUWaveColorRebuild] Hooked %@ (%lu methods)", name, (unsigned long)installed);
        MRWRReport(@"hooked", @{@"result": @"waitingForWaveform"});
    }
}

static void MRWRInstallAvailableClasses(void) {
    // Known original target first; derived MRU waveform classes may override
    // layout methods and can be considered only with a confirmed bars getter.
    Class primary = objc_getClass("MRUWaveformView");
    if (primary && [primary isSubclassOfClass:UIView.class]) MRWRHookClass(primary);
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        Class cls = classes[i];
        NSString *name = NSStringFromClass(cls);
        if (![name hasPrefix:@"MRU"] || [name rangeOfString:@"Waveform"].location == NSNotFound ||
            ![cls isSubclassOfClass:UIView.class] || cls == primary) continue;
        if (class_getInstanceMethod(cls, sel_registerName("barsView")) ||
            class_getInstanceVariable(cls, "_barsView") ||
            class_getInstanceMethod(cls, sel_registerName("bars")) ||
            class_getInstanceVariable(cls, "_bars")) MRWRHookClass(cls);
    }
    free(classes);
}

static void MRWRScheduleInstall(void) {
    if (__sync_lock_test_and_set(&gInstallQueued, 1)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        __sync_lock_release(&gInstallQueued);
        @autoreleasepool { MRWRInstallAvailableClasses(); }
    });
}

static void MRWRImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)header; (void)slide;
    // Do no Objective-C class lookup while dyld owns its loader lock.
    MRWRScheduleInstall();
}

static void MRWRPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPreferences = MRWRReadPreferences();
        for (UIView *wave in gWaveViews.allObjects) {
            /* 改设置 = 重新给一次机会 */
            objc_setAssociatedObject(wave, &kMRWRGiveUpKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            MRWRRefresh(wave);
            [wave setNeedsLayout];
        }
    });
}

__attribute__((constructor)) static void MRWRInitialize(void) {
    @autoreleasepool {
        NSString *process = NSProcessInfo.processInfo.processName;
        if (![process isEqualToString:@"SpringBoard"] &&
            ![process isEqualToString:@"MediaRemoteUI"]) return;
        gPreferences = MRWRReadPreferences();
        gWaveViews = [NSHashTable weakObjectsHashTable];
        gHookedClasses = [NSMutableSet set];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            MRWRPreferencesChanged, (__bridge CFStringRef)MRWRPreferencesNotification, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        dispatch_async(dispatch_get_main_queue(), ^{
            MRWRReport(@"loaded", @{@"result": @"waitingForClass"});
            MRWRInstallAvailableClasses();
        });
        _dyld_register_func_for_add_image(MRWRImageAdded);
    }
}
