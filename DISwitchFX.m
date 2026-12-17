// 漂流岛 DISwitchFX 3.2.36
// 全局开关的两套视频效果(粒子昼夜 / 光影昼夜)不再外挂 hook 系统 UISwitch，
// 而是直接接入内嵌「骚强动态开关」的 Scene 渲染引擎：
//   原版 SaoqiangSwitchArt*Scene 的
//   -updateInLayer:bounds:theme:on:rtl:enabled:scale:motion:rotate:transition:
// 当 theme 为被删除主题空出的索引 1(粒子昼夜开关) / 3(光影昼夜开关) 时，
// 用本文件的矢量 CALayer 实现铺设到传入的 layer 上；其余主题照常走原实现。
// 设置页 LIVE PREVIEW、设置页内开关、系统其它 App 的 UISwitch 全部调用同一个
// Scene 方法，所以预览与实际显示永远一致。
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdarg.h>
#import <unistd.h>
#import <signal.h>
#import <string.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>

#define kDIFXThemeParticle 1L   /* 原「须佐与夜凯」索引，已从菜单删除 */
#define kDIFXThemeGlass    3L   /* 原「极光」索引，已从菜单删除 */

static void diFXLog(NSString *fmt, ...) {
    @try {
        va_list ap;
        va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *line = [NSString stringWithFormat:@"[FX] %@\n", msg];
        NSString *path = @"/var/mobile/Library/Logs/driftisland-fx.log";
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) [d writeToFile:path atomically:NO];
        else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) { [fh seekToEndOfFile]; [fh writeData:d]; [fh closeFile]; }
        }
    } @catch (NSException *e) { }
}

/* ============================ 基础工具 ============================ */
static UIColor *diFXC(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}
static CGFloat diFXClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}
static UIBezierPath *diFXRounded(CGRect r, CGFloat rad) {
    if (rad < 0) rad = 0;
    if (rad > MIN(r.size.width, r.size.height) / 2.0) rad = MIN(r.size.width, r.size.height) / 2.0;
    return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:rad];
}
static void diFXDisableActions(void (^block)(void)) {
    if (!block) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    block();
    [CATransaction commit];
}
static void diFXSetPath(CAShapeLayer *sh, UIBezierPath *path) {
    if (!sh) return;
    diFXDisableActions(^{ sh.path = path ? path.CGPath : NULL; });
}
static void diFXSetFrame(CALayer *l, CGRect f) {
    if (!l) return;
    diFXDisableActions(^{ l.frame = f; });
}
static void diFXSetBounds(CALayer *l, CGRect b) {
    if (!l) return;
    diFXDisableActions(^{ l.bounds = b; });
}
static void diFXAnimNumber(CALayer *l, NSString *key, id from, id to, CFTimeInterval dur, NSString *timing) {
    if (!l || dur <= 0.001) return;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:key];
    a.fromValue = from;
    a.toValue = to;
    a.duration = dur;
    a.timingFunction = [CAMediaTimingFunction functionWithName:timing ?: kCAMediaTimingFunctionEaseInEaseOut];
    [l addAnimation:a forKey:[@"fx_" stringByAppendingString:key]];
}
static void diFXAnimOpacity(CALayer *l, CGFloat newOpacity, CFTimeInterval dur) {
    if (!l) return;
    CGFloat old = (CGFloat)l.opacity;
    diFXDisableActions(^{ l.opacity = (float)newOpacity; });
    if (dur > 0.001 && fabs(old - newOpacity) > 0.001) {
        diFXAnimNumber(l, @"opacity", @(old), @(newOpacity), dur, kCAMediaTimingFunctionEaseInEaseOut);
    }
}
static void diFXAnimColor(CALayer *l, NSString *key, id oldColor, id newColor, CFTimeInterval dur) {
    if (!l || !oldColor || !newColor) return;
    if (dur <= 0.001) return;
    if (!CFEqual((__bridge CFTypeRef)oldColor, (__bridge CFTypeRef)newColor)) {
        diFXAnimNumber(l, key, oldColor, newColor, dur, kCAMediaTimingFunctionEaseInEaseOut);
    }
}
static void diFXAnimGradientColors(CAGradientLayer *l, NSArray *newColors, CFTimeInterval dur) {
    if (!l) return;
    NSArray *old = l.colors;
    diFXDisableActions(^{ l.colors = newColors; });
    if (dur > 0.001 && old.count == newColors.count) {
        diFXAnimNumber(l, @"colors", old, newColors, dur, kCAMediaTimingFunctionEaseInEaseOut);
    }
}
static CGFloat diFXScreenScale(void) {
    CGFloat sc = 3.0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    @try { sc = [UIScreen mainScreen].scale; } @catch (NSException *e) { sc = 3.0; }
#pragma clang diagnostic pop
    if (sc < 1.0) sc = 3.0;
    return sc;
}

static void diFXAnimSpringPosition(CALayer *l, CGPoint target, CFTimeInterval dur, NSString *key) {
    if (!l) return;
    CGPoint from = l.position;
    if (dur <= 0.001 || CGPointEqualToPoint(from, target)) {
        diFXDisableActions(^{ l.position = target; });
        return;
    }
    CASpringAnimation *sp = [CASpringAnimation animationWithKeyPath:@"position"];
    sp.fromValue = [NSValue valueWithCGPoint:from];
    sp.toValue = [NSValue valueWithCGPoint:target];
    sp.duration = MAX(0.34, dur);
    sp.damping = 15.0;
    sp.stiffness = 220.0;
    sp.mass = 1.0;
    sp.initialVelocity = 0.0;
    diFXDisableActions(^{ l.position = target; });
    [l addAnimation:sp forKey:key ?: @"fxSpring"];
}

/* ============================ 通用矢量片段 ============================ */
/* 点阵太阳: 中心由小圆点聚成方阵 + 8 条点线射线 */
static UIBezierPath *diFXSunDottedPath(CGFloat d) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat g = d * 0.48;           /* 图标整体尺寸 */
    CGFloat c = d / 2.0;
    CGFloat dotR = MAX(0.42, g * 0.045);
    CGFloat step = g * 0.085;
    for (NSInteger i = -2; i <= 2; i++) {
        for (NSInteger j = -2; j <= 2; j++) {
            if (labs(i) + labs(j) > 3) continue;
            CGPoint pt = CGPointMake(c + i * step, c + j * step);
            [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(pt.x - dotR, pt.y - dotR, dotR * 2, dotR * 2)]];
        }
    }
    CGFloat r0 = g * 0.30, r1 = g * 0.50;
    for (int k = 0; k < 8; k++) {
        CGFloat ang = (CGFloat)k * (CGFloat)M_PI / 4.0;
        for (int s = 0; s < 3; s++) {
            CGFloat r = r0 + (r1 - r0) * (CGFloat)s / 2.0;
            CGPoint pt = CGPointMake(c + cos(ang) * r, c + sin(ang) * r);
            CGFloat rr = dotR * (s == 2 ? 0.85 : 1.0);
            [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(pt.x - rr, pt.y - rr, rr * 2, rr * 2)]];
        }
    }
    return p;
}

/* 点阵弯月 + 星点 */
static UIBezierPath *diFXMoonPixelPath(CGFloat d) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat g = d * 0.46;
    CGFloat ox = (d - g) / 2.0, oy = (d - g) / 2.0;
    CGFloat cell = g / 10.0;
    CGFloat cx = ox + g * 0.47, cy = oy + g * 0.54;
    CGFloat R = g * 0.46;
    CGFloat cutX = cx + g * 0.30, cutY = cy - g * 0.24;
    CGFloat cutR = g * 0.42;
    for (int i = 0; i < 10; i++) {
        for (int j = 0; j < 10; j++) {
            CGPoint pt = CGPointMake(ox + (CGFloat)i * cell + cell / 2.0, oy + (CGFloat)j * cell + cell / 2.0);
            CGFloat dx = pt.x - cx, dy = pt.y - cy;
            CGFloat dx2 = pt.x - cutX, dy2 = pt.y - cutY;
            BOOL inside = (dx * dx + dy * dy) <= R * R;
            BOOL cut = (dx2 * dx2 + dy2 * dy2) <= cutR * cutR;
            if (inside && !cut) {
                CGFloat inset = cell * 0.13;
                [p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(ox + i * cell + inset, oy + j * cell + inset, cell - inset * 2, cell - inset * 2) cornerRadius:cell * 0.12]];
            }
        }
    }
    /* 星星: 十字点 + 两个小点 */
    CGFloat starCell = cell * 0.92;
    CGPoint st = CGPointMake(ox + g * 0.82, oy + g * 0.16);
    NSArray<NSValue *> *plus = @[[NSValue valueWithCGPoint:CGPointMake(0, 0)],
                                 [NSValue valueWithCGPoint:CGPointMake(1, 0)],
                                 [NSValue valueWithCGPoint:CGPointMake(-1, 0)],
                                 [NSValue valueWithCGPoint:CGPointMake(0, 1)],
                                 [NSValue valueWithCGPoint:CGPointMake(0, -1)]];
    for (NSValue *v in plus) {
        CGPoint o = v.CGPointValue;
        CGRect rr = CGRectMake(st.x + o.x * starCell - starCell * 0.42, st.y + o.y * starCell - starCell * 0.42, starCell * 0.84, starCell * 0.84);
        [p appendPath:[UIBezierPath bezierPathWithRoundedRect:rr cornerRadius:starCell * 0.14]];
    }
    NSArray<NSValue *> *dots = @[[NSValue valueWithCGPoint:CGPointMake(ox + g * 0.66, oy + g * 0.05)],
                                 [NSValue valueWithCGPoint:CGPointMake(ox + g * 0.95, oy + g * 0.36)]];
    for (NSValue *v in dots) {
        CGPoint pt = v.CGPointValue;
        CGFloat r = cell * 0.36;
        [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(pt.x - r, pt.y - r, r * 2, r * 2)]];
    }
    return p;
}

/* 实心太阳(光影款): 中心圆 + 8 条尖射线 */
static UIBezierPath *diFXSunSolidPath(CGFloat d) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat g = d * 0.44;
    CGFloat c = d / 2.0;
    CGFloat coreR = g * 0.20;
    [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - coreR, c - coreR, coreR * 2, coreR * 2)]];
    for (int k = 0; k < 8; k++) {
        CGFloat ang = (CGFloat)k * (CGFloat)M_PI / 4.0;
        CGFloat ca = cos(ang), sa = sin(ang);
        CGFloat r0 = g * 0.265, r1 = g * 0.50, w = g * 0.055;
        CGPoint a = CGPointMake(c + ca * r0 - sa * w, c + sa * r0 + ca * w);
        CGPoint b = CGPointMake(c + ca * r0 + sa * w, c + sa * r0 - ca * w);
        CGPoint tip = CGPointMake(c + ca * r1, c + sa * r1);
        UIBezierPath *tri = [UIBezierPath bezierPath];
        [tri moveToPoint:a]; [tri addLineToPoint:tip]; [tri addLineToPoint:b]; [tri closePath];
        [p appendPath:tri];
    }
    return p;
}
/* 实心弯月(光影款) */
static UIBezierPath *diFXMoonSolidPath(CGFloat d) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat g = d * 0.44;
    CGFloat c = d / 2.0;
    CGFloat mr = g * 0.46;
    [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - mr, c - mr, mr * 2, mr * 2)]];
    CGFloat ox = mr * 0.52, oy = -mr * 0.34;
    [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c + ox - mr * 0.94, c + oy - mr * 0.94, mr * 1.88, mr * 1.88)]];
    p.usesEvenOddFillRule = YES;
    return p;
}

/* ============================ 渲染基类 ============================ */
@interface DIFXArtBase : NSObject
@property (nonatomic, strong) CALayer *root;
@property (nonatomic, assign) NSInteger style;
@property (nonatomic, assign) CGSize builtSize;
@property (nonatomic, assign) BOOL hasState;
@property (nonatomic, assign) BOOL lastOn;
- (instancetype)initWithStyle:(NSInteger)style;
- (void)applyBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion transition:(double)transition;
- (void)remove;
@end

@implementation DIFXArtBase
- (instancetype)initWithStyle:(NSInteger)style {
    self = [super init];
    if (self) {
        _style = style;
        _root = [CALayer layer];
        _root.masksToBounds = NO;
        _root.backgroundColor = [UIColor clearColor].CGColor;
    }
    return self;
}
- (void)applyBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion transition:(double)transition { }
- (void)remove {
    @try { [_root removeFromSuperlayer]; } @catch (NSException *e) { }
    for (CALayer *l in [_root.sublayers copy]) { @try { [l removeAllAnimations]; } @catch (NSException *e) { } }
}
@end

/* ==================== 样式 1: 粒子昼夜开关 ==================== */
@interface DIFXParticleArt : DIFXArtBase
@property (nonatomic, strong) CAShapeLayer *trackShadow;
@property (nonatomic, strong) CAGradientLayer *trackGrad;
@property (nonatomic, strong) CAShapeLayer *trackMask;
@property (nonatomic, strong) CAShapeLayer *trackRim;
@property (nonatomic, strong) CALayer *glowWrap;
@property (nonatomic, strong) CAShapeLayer *glowWide;
@property (nonatomic, strong) CAShapeLayer *glowCore;
@property (nonatomic, strong) CALayer *thumb;
@property (nonatomic, strong) CAShapeLayer *thumbShadow;
@property (nonatomic, strong) CAGradientLayer *thumbGrad;
@property (nonatomic, strong) CAShapeLayer *thumbRim;
@property (nonatomic, strong) CAShapeLayer *thumbSheen;
@property (nonatomic, strong) CAShapeLayer *sunIcon;
@property (nonatomic, strong) CAShapeLayer *moonIcon;
@property (nonatomic, strong) CALayer *particleHost;
@property (nonatomic, assign) CGFloat thumbD;
@property (nonatomic, assign) CGFloat glowPathD;
@end

@implementation DIFXParticleArt

- (instancetype)initWithStyle:(NSInteger)style {
    self = [super initWithStyle:style];
    if (self) {
        _trackShadow = [CAShapeLayer layer];
        _trackShadow.fillColor = [UIColor blackColor].CGColor;
        _trackShadow.strokeColor = [UIColor clearColor].CGColor;
        _trackShadow.shadowColor = [UIColor blackColor].CGColor;
        _trackShadow.shadowOpacity = 0.30f;
        _trackShadow.shadowRadius = 4.0;
        _trackShadow.shadowOffset = CGSizeMake(0, 1.8);

        _trackGrad = [CAGradientLayer layer];
        _trackGrad.startPoint = CGPointMake(0.5, 0.0);
        _trackGrad.endPoint = CGPointMake(0.5, 1.0);
        _trackMask = [CAShapeLayer layer];
        _trackMask.fillColor = [UIColor blackColor].CGColor;
        _trackMask.strokeColor = [UIColor clearColor].CGColor;
        _trackGrad.mask = _trackMask;

        _trackRim = [CAShapeLayer layer];
        _trackRim.fillColor = [UIColor clearColor].CGColor;

        _glowWrap = [CALayer layer];
        _glowWrap.masksToBounds = NO;
        _glowWide = [CAShapeLayer layer];
        _glowWide.fillColor = [UIColor clearColor].CGColor;
        _glowWide.lineCap = kCALineCapRound;
        _glowWide.lineJoin = kCALineJoinRound;
        _glowCore = [CAShapeLayer layer];
        _glowCore.fillColor = [UIColor clearColor].CGColor;
        _glowCore.lineCap = kCALineCapRound;
        _glowCore.lineJoin = kCALineJoinRound;

        _thumb = [CALayer layer];
        _thumb.masksToBounds = NO;
        _thumbShadow = [CAShapeLayer layer];
        _thumbShadow.fillColor = [UIColor blackColor].CGColor;
        _thumbShadow.strokeColor = [UIColor clearColor].CGColor;
        _thumbShadow.shadowColor = [UIColor blackColor].CGColor;
        _thumbShadow.shadowOpacity = 0.24f;
        _thumbShadow.shadowRadius = 3.0;
        _thumbShadow.shadowOffset = CGSizeMake(0, 1.5);

        _thumbGrad = [CAGradientLayer layer];
        _thumbGrad.startPoint = CGPointMake(0.25, 0.0);
        _thumbGrad.endPoint = CGPointMake(0.75, 1.0);
        _thumbGrad.masksToBounds = YES;

        _thumbRim = [CAShapeLayer layer];
        _thumbRim.fillColor = [UIColor clearColor].CGColor;
        _thumbRim.lineWidth = 0.8;

        _thumbSheen = [CAShapeLayer layer];
        _thumbSheen.fillColor = [UIColor clearColor].CGColor;
        _thumbSheen.lineCap = kCALineCapRound;

        _sunIcon = [CAShapeLayer layer];
        _sunIcon.fillColor = diFXC(0.20, 0.20, 0.23, 1).CGColor;
        _sunIcon.strokeColor = [UIColor clearColor].CGColor;
        _moonIcon = [CAShapeLayer layer];
        _moonIcon.fillColor = diFXC(0.98, 0.98, 0.99, 1).CGColor;
        _moonIcon.strokeColor = [UIColor clearColor].CGColor;
        _moonIcon.shadowColor = diFXC(0.50, 0.56, 1.0, 0.9).CGColor;
        _moonIcon.shadowOpacity = 0.75f;
        _moonIcon.shadowRadius = 2.5;
        _moonIcon.shadowOffset = CGSizeZero;

        _particleHost = [CALayer layer];
        _particleHost.masksToBounds = NO;

        [self.root addSublayer:_trackShadow];
        [self.root addSublayer:_trackGrad];
        [self.root addSublayer:_trackRim];
        [self.root addSublayer:_glowWrap];
        [_glowWrap addSublayer:_glowWide];
        [_glowWrap addSublayer:_glowCore];
        [self.root addSublayer:_thumb];
        [_thumb addSublayer:_thumbShadow];
        [_thumb addSublayer:_thumbGrad];
        [_thumb addSublayer:_thumbRim];
        [_thumb addSublayer:_thumbSheen];
        [_thumb addSublayer:_sunIcon];
        [_thumb addSublayer:_moonIcon];
        [self.root addSublayer:_particleHost];
    }
    return self;
}

- (void)layoutForSize:(CGSize)size {
    CGFloat w = size.width, h = size.height;
    if (w < 14 || h < 10) return;
    CGRect b = CGRectMake(0, 0, w, h);
    CGFloat cr = h * 0.30;
    CGFloat d = h * 0.84;
    self.thumbD = d;

    diFXSetFrame(self.trackShadow, b);
    diFXSetPath(self.trackShadow, diFXRounded(CGRectInset(b, 0.5, 0.5), cr));
    self.trackGrad.frame = b;
    self.trackMask.frame = b;
    diFXSetPath(self.trackMask, diFXRounded(b, cr));

    CGFloat lw = MAX(0.9, h * 0.032);
    diFXSetFrame(self.trackRim, b);
    UIBezierPath *rim = diFXRounded(CGRectInset(b, lw / 2.0, lw / 2.0), cr - lw / 2.0);
    diFXSetPath(self.trackRim, rim);
    self.trackRim.lineWidth = lw;

    /* thumb 容器: bounds (0,0,d,d) */
    diFXSetBounds(self.thumb, CGRectMake(0, 0, d, d));
    diFXSetFrame(self.thumbShadow, CGRectMake(0, 0, d, d));
    CGFloat crT = d * 0.30;
    diFXSetPath(self.thumbShadow, diFXRounded(CGRectMake(0, 0, d, d), crT));
    self.thumbGrad.frame = CGRectMake(0, 0, d, d);
    self.thumbGrad.cornerRadius = crT;
    diFXSetFrame(self.thumbRim, CGRectMake(0, 0, d, d));
    diFXSetPath(self.thumbRim, diFXRounded(CGRectInset(CGRectMake(0, 0, d, d), 0.45, 0.45), crT - 0.45));

    /* 顶部玻璃高光: 沿上边的短弧 */
    diFXSetFrame(self.thumbSheen, CGRectMake(0, 0, d, d));
    UIBezierPath *sheen = [UIBezierPath bezierPath];
    [sheen moveToPoint:CGPointMake(d * 0.22, d * 0.085)];
    [sheen addQuadCurveToPoint:CGPointMake(d * 0.78, d * 0.085) controlPoint:CGPointMake(d * 0.5, d * 0.025)];
    diFXSetPath(self.thumbSheen, sheen);
    self.thumbSheen.lineWidth = MAX(0.8, d * 0.045);

    /* 图标 */
    diFXSetFrame(self.sunIcon, CGRectMake(0, 0, d, d));
    diFXSetPath(self.sunIcon, diFXSunDottedPath(d));
    diFXSetFrame(self.moonIcon, CGRectMake(0, 0, d, d));
    diFXSetPath(self.moonIcon, diFXMoonPixelPath(d));

    /* 发光 L 弧: glowWrap 局部坐标 (0..2.8D, 0..2.6D)，thumb 中心位于 (1.2D, 1.2D) */
    CGFloat D = d;
    self.glowPathD = D;
    diFXDisableActions(^{
        self.glowWrap.anchorPoint = CGPointMake(0, 0);
        self.glowWrap.bounds = CGRectMake(0, 0, D * 2.8, D * 2.6);
    });
    CGFloat cx = D * 1.2, cy = D * 1.2;
    CGFloat e = D * 0.085;
    CGFloat r = D * 0.30;
    CGFloat xL = cx - D / 2.0 - e;
    CGFloat yTop = cy - D * 0.02;
    CGFloat yBot = cy + D / 2.0 + e;
    CGFloat xEnd = cx + D * 0.02;
    UIBezierPath *arc = [UIBezierPath bezierPath];
    [arc moveToPoint:CGPointMake(xL, yTop)];
    [arc addLineToPoint:CGPointMake(xL, yBot - r)];
    [arc addArcWithCenter:CGPointMake(xL + r, yBot - r) radius:r startAngle:(CGFloat)M_PI endAngle:(CGFloat)M_PI / 2.0 clockwise:NO];
    [arc addLineToPoint:CGPointMake(xEnd, yBot)];
    diFXSetPath(self.glowWide, arc);
    diFXSetPath(self.glowCore, arc);
    self.glowWide.lineWidth = MAX(3.0, D * 0.17);
    self.glowCore.lineWidth = MAX(1.2, D * 0.045);

    diFXSetFrame(self.particleHost, b);
    self.builtSize = size;
}

- (void)applyBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion transition:(double)transition {
    CGFloat w = bounds.size.width, h = bounds.size.height;
    if (w < 14 || h < 10) { self.hasState = NO; return; }
    BOOL sizeChanged = !CGSizeEqualToSize(self.builtSize, bounds.size);
    if (sizeChanged) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.root.frame = bounds;
        [CATransaction commit];
        [self layoutForSize:bounds.size];
    }
    BOOL changed = self.hasState && (on != self.lastOn);
    CFTimeInterval dur = (transition > 0.001) ? diFXClamp(transition, 0.12, 0.6) : 0.34;
    if (!changed) dur = 0.0;

    CGFloat d = self.thumbD;
    CGFloat margin = (h - d) / 2.0;
    CGFloat tx = on ? (w - margin - d) : margin;
    CGFloat ty = margin;
    CGPoint thumbCenter = CGPointMake(tx + d / 2.0, ty + d / 2.0);

    UIColor *trackTop = on ? diFXC(0.992, 0.988, 0.980, 1.0) : diFXC(0.115, 0.115, 0.135, 1.0);
    UIColor *trackBot = on ? diFXC(0.905, 0.898, 0.882, 1.0) : diFXC(0.040, 0.040, 0.048, 1.0);
    UIColor *rimCol = on ? diFXC(1.0, 1.0, 1.0, 0.85) : diFXC(1.0, 1.0, 1.0, 0.10);
    UIColor *thumbTop = on ? diFXC(1.0, 1.0, 1.0, 1.0) : diFXC(0.215, 0.215, 0.240, 1.0);
    UIColor *thumbBot = on ? diFXC(0.945, 0.940, 0.930, 1.0) : diFXC(0.105, 0.105, 0.120, 1.0);
    UIColor *thumbRim = on ? diFXC(0.84, 0.84, 0.86, 0.85) : diFXC(1.0, 1.0, 1.0, 0.16);
    UIColor *accent = on ? diFXC(1.0, 0.66, 0.20, 1.0) : diFXC(0.46, 0.52, 1.0, 1.0);
    UIColor *accentBright = on ? diFXC(1.0, 0.80, 0.42, 1.0) : diFXC(0.72, 0.77, 1.0, 1.0);

    /* 轨道颜色 */
    diFXAnimGradientColors(self.trackGrad, @[(id)trackTop.CGColor, (id)trackBot.CGColor], dur);
    UIColor *oldRim = [UIColor colorWithCGColor:self.trackRim.strokeColor] ?: rimCol;
    diFXAnimColor(self.trackRim, @"strokeColor", (id)oldRim.CGColor, (id)rimCol.CGColor, dur);
    diFXDisableActions(^{ self.trackRim.strokeColor = rimCol.CGColor; });
    self.trackRim.shadowColor = [UIColor clearColor].CGColor;

    /* 轨道阴影 */
    self.trackShadow.shadowOpacity = on ? 0.22f : 0.55f;
    self.trackShadow.shadowRadius = on ? 3.0 : 5.0;

    /* 滑块 */
    diFXAnimGradientColors(self.thumbGrad, @[(id)thumbTop.CGColor, (id)thumbBot.CGColor], dur);
    diFXDisableActions(^{ self.thumbRim.strokeColor = thumbRim.CGColor; });
    self.thumbGrad.borderWidth = 0.0;

    /* 阴影颜色/强度 */
    self.thumbShadow.shadowColor = (on ? [UIColor blackColor] : [UIColor blackColor]).CGColor;
    self.thumbShadow.shadowOpacity = on ? 0.26f : 0.55f;
    self.thumbShadow.shadowRadius = on ? 3.0 : 5.5;
    self.thumbShadow.shadowOffset = CGSizeMake(0, on ? 1.6 : 2.0);

    /* 高光 */
    self.thumbSheen.strokeColor = (on ? diFXC(1, 1, 1, 0.95) : diFXC(1, 1, 1, 0.22)).CGColor;

    /* 图标状态 */
    diFXAnimOpacity(self.sunIcon, on ? 1.0 : 0.0, dur);
    diFXAnimOpacity(self.moonIcon, on ? 0.0 : 1.0, dur);
    diFXDisableActions(^{
        self.sunIcon.fillColor = diFXC(0.20, 0.20, 0.23, 1).CGColor;
        self.moonIcon.fillColor = diFXC(0.98, 0.98, 0.99, 1).CGColor;
    });

    /* 发光弧颜色 */
    UIColor *oldWide = [UIColor colorWithCGColor:self.glowWide.strokeColor] ?: accent;
    UIColor *oldCore = [UIColor colorWithCGColor:self.glowCore.strokeColor] ?: accentBright;
    diFXAnimColor(self.glowWide, @"strokeColor", (id)oldWide.CGColor, (id)accent.CGColor, dur);
    diFXAnimColor(self.glowCore, @"strokeColor", (id)oldCore.CGColor, (id)accentBright.CGColor, dur);
    diFXDisableActions(^{
        self.glowWide.strokeColor = accent.CGColor;
        self.glowCore.strokeColor = accentBright.CGColor;
        self.glowWide.shadowColor = accent.CGColor;
        self.glowWide.shadowOpacity = 0.95f;
        self.glowWide.shadowRadius = MAX(4.0, d * 0.22);
        self.glowWide.shadowOffset = CGSizeZero;
        self.glowCore.shadowColor = accentBright.CGColor;
        self.glowCore.shadowOpacity = 1.0f;
        self.glowCore.shadowRadius = MAX(2.5, d * 0.12);
        self.glowCore.shadowOffset = CGSizeZero;
        self.glowWide.opacity = on ? 0.42f : 0.55f;
        self.glowCore.opacity = on ? 0.95f : 1.0f;
    });

    /* 定位: glowWrap 采用 anchorPoint(0,0)，position 即左上角 */
    CGPoint glowPos = CGPointMake(thumbCenter.x - d * 1.2, thumbCenter.y - d * 1.2);
    if (!self.hasState || sizeChanged) {
        diFXDisableActions(^{
            self.thumb.position = thumbCenter;
            self.glowWrap.anchorPoint = CGPointMake(0, 0);
            self.glowWrap.position = glowPos;
        });
    } else if (changed) {
        diFXAnimSpringPosition(self.thumb, thumbCenter, dur, @"fxThumbMove");
        diFXAnimSpringPosition(self.glowWrap, glowPos, dur, @"fxGlowMove");
        /* 光晕呼吸 */
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @(0.25);
        pulse.toValue = @(on ? 0.95 : 1.0);
        pulse.duration = 0.42;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [self.glowCore addAnimation:pulse forKey:@"fxGlowPulse"];
        [self spawnParticles];
    }

    self.root.opacity = enabled ? 1.0f : 0.45f;
    self.lastOn = on;
    self.hasState = YES;
}

- (void)spawnParticles {
    if (!self.particleHost) return;
    BOOL on = self.lastOn;
    CGPoint c = self.thumb.position;
    if (CGPointEqualToPoint(c, CGPointZero)) return;
    UIColor *accent = on ? diFXC(1.0, 0.70, 0.28, 1) : diFXC(0.58, 0.64, 1.0, 1);
    CGFloat d = self.thumbD;
    for (NSInteger i = 0; i < 16; i++) {
        CAShapeLayer *dot = [CAShapeLayer layer];
        CGFloat sz = MAX(1.4, d * ((i % 3 == 0) ? 0.075 : 0.05));
        dot.bounds = CGRectMake(0, 0, sz, sz);
        dot.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz, sz) cornerRadius:sz * 0.3].CGPath;
        dot.position = c;
        dot.fillColor = ((i % 4) == 0 ? [UIColor whiteColor] : accent).CGColor;
        dot.opacity = 0;
        [self.particleHost addSublayer:dot];
        CGFloat ang = ((CGFloat)i / 16.0) * (CGFloat)M_PI * 2.0 + (CGFloat)(i % 3) * 0.22;
        CGFloat dist = d * (0.42 + (CGFloat)(i % 4) * 0.12);
        CGPoint end = CGPointMake(c.x + cos(ang) * dist, c.y + sin(ang) * dist * 0.9);
        CAAnimationGroup *grp = [CAAnimationGroup animation];
        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue = [NSValue valueWithCGPoint:c];
        move.toValue = [NSValue valueWithCGPoint:end];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(1.0);
        fade.toValue = @(0.0);
        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        sc.fromValue = @(1.0);
        sc.toValue = @(0.3);
        grp.animations = @[move, fade, sc];
        grp.duration = 0.42 + (double)(i % 3) * 0.07;
        grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        grp.fillMode = kCAFillModeForwards;
        grp.removedOnCompletion = YES;
        dot.opacity = 1.0f;
        [dot addAnimation:grp forKey:@"fxBurst"];
        __weak CAShapeLayer *wd = dot;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [wd removeFromSuperlayer]; });
    }
}
@end

/* ==================== 样式 2: 光影昼夜开关 ==================== */
@interface DIFXGlassArt : DIFXArtBase
@property (nonatomic, strong) CAShapeLayer *capsuleShadow;
@property (nonatomic, strong) CAShapeLayer *capsuleGlow;
@property (nonatomic, strong) CAGradientLayer *capsuleGrad;
@property (nonatomic, strong) CAGradientLayer *capsuleTop;
@property (nonatomic, strong) CAShapeLayer *capsuleRim;
@property (nonatomic, strong) CATextLayer *lightText;
@property (nonatomic, strong) CATextLayer *darkText;
@property (nonatomic, strong) CALayer *knobWrap;
@property (nonatomic, strong) CAShapeLayer *knobRing;
@property (nonatomic, strong) CAShapeLayer *knobShadow;
@property (nonatomic, strong) CAGradientLayer *knobGrad;
@property (nonatomic, strong) CAShapeLayer *knobRim;
@property (nonatomic, strong) CAShapeLayer *knobArc;
@property (nonatomic, strong) CAShapeLayer *sunIcon;
@property (nonatomic, strong) CAShapeLayer *moonIcon;
@property (nonatomic, assign) CGFloat knobD;
@property (nonatomic, assign) CGFloat capsuleH;
@end

@implementation DIFXGlassArt

- (instancetype)initWithStyle:(NSInteger)style {
    self = [super initWithStyle:style];
    if (self) {
        _capsuleShadow = [CAShapeLayer layer];
        _capsuleShadow.fillColor = [UIColor blackColor].CGColor;
        _capsuleShadow.strokeColor = [UIColor clearColor].CGColor;
        _capsuleShadow.shadowColor = [UIColor blackColor].CGColor;
        _capsuleShadow.shadowOpacity = 0.32f;
        _capsuleShadow.shadowRadius = 4.0;
        _capsuleShadow.shadowOffset = CGSizeMake(0, 2.2);

        _capsuleGlow = [CAShapeLayer layer];
        _capsuleGlow.fillColor = [UIColor clearColor].CGColor;
        _capsuleGlow.strokeColor = [UIColor colorWithWhite:1 alpha:0.0].CGColor;

        _capsuleGrad = [CAGradientLayer layer];
        _capsuleGrad.startPoint = CGPointMake(0.5, 0.0);
        _capsuleGrad.endPoint = CGPointMake(0.5, 1.0);
        _capsuleGrad.masksToBounds = YES;

        _capsuleTop = [CAGradientLayer layer];
        _capsuleTop.startPoint = CGPointMake(0.5, 0.0);
        _capsuleTop.endPoint = CGPointMake(0.5, 1.0);
        _capsuleTop.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.32].CGColor,
                               (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor];

        _capsuleRim = [CAShapeLayer layer];
        _capsuleRim.fillColor = [UIColor clearColor].CGColor;

        _lightText = [CATextLayer layer];
        _lightText.alignmentMode = kCAAlignmentCenter;
        _lightText.contentsScale = MAX(2.0, diFXScreenScale());
        _lightText.string = @"Light";
        _lightText.foregroundColor = [UIColor whiteColor].CGColor;
        _lightText.truncationMode = kCATruncationNone;

        _darkText = [CATextLayer layer];
        _darkText.alignmentMode = kCAAlignmentCenter;
        _darkText.contentsScale = MAX(2.0, diFXScreenScale());
        _darkText.string = @"Dark";
        _darkText.foregroundColor = [UIColor colorWithWhite:1 alpha:0.72].CGColor;
        _darkText.truncationMode = kCATruncationNone;

        _knobWrap = [CALayer layer];
        _knobWrap.masksToBounds = NO;
        _knobRing = [CAShapeLayer layer];
        _knobRing.fillColor = [UIColor clearColor].CGColor;
        _knobRing.lineWidth = 1.0;
        _knobShadow = [CAShapeLayer layer];
        _knobShadow.fillColor = [UIColor blackColor].CGColor;
        _knobShadow.strokeColor = [UIColor clearColor].CGColor;
        _knobShadow.shadowColor = [UIColor blackColor].CGColor;
        _knobShadow.shadowOpacity = 0.35f;
        _knobShadow.shadowRadius = 4.5;
        _knobShadow.shadowOffset = CGSizeMake(0, 2.0);

        _knobGrad = [CAGradientLayer layer];
        _knobGrad.startPoint = CGPointMake(0.5, 0.0);
        _knobGrad.endPoint = CGPointMake(0.5, 1.0);
        _knobGrad.masksToBounds = YES;

        _knobRim = [CAShapeLayer layer];
        _knobRim.fillColor = [UIColor clearColor].CGColor;
        _knobArc = [CAShapeLayer layer];
        _knobArc.fillColor = [UIColor clearColor].CGColor;
        _knobArc.lineCap = kCALineCapRound;

        _sunIcon = [CAShapeLayer layer];
        _sunIcon.fillColor = [UIColor whiteColor].CGColor;
        _sunIcon.strokeColor = [UIColor clearColor].CGColor;
        _sunIcon.fillRule = kCAFillRuleNonZero;
        _sunIcon.shadowColor = [UIColor whiteColor].CGColor;
        _sunIcon.shadowOpacity = 0.55f;
        _sunIcon.shadowRadius = 2.5;
        _sunIcon.shadowOffset = CGSizeZero;

        _moonIcon = [CAShapeLayer layer];
        _moonIcon.fillColor = [UIColor whiteColor].CGColor;
        _moonIcon.strokeColor = [UIColor clearColor].CGColor;
        _moonIcon.fillRule = kCAFillRuleEvenOdd;
        _moonIcon.shadowColor = [UIColor whiteColor].CGColor;
        _moonIcon.shadowOpacity = 0.9f;
        _moonIcon.shadowRadius = 3.2;
        _moonIcon.shadowOffset = CGSizeZero;

        [self.root addSublayer:_capsuleShadow];
        [self.root addSublayer:_capsuleGlow];
        [self.root addSublayer:_capsuleGrad];
        [self.root addSublayer:_capsuleTop];
        [self.root addSublayer:_capsuleRim];
        [self.root addSublayer:_lightText];
        [self.root addSublayer:_darkText];
        [self.root addSublayer:_knobWrap];
        [_knobWrap addSublayer:_knobRing];
        [_knobWrap addSublayer:_knobShadow];
        [_knobWrap addSublayer:_knobGrad];
        [_knobWrap addSublayer:_knobRim];
        [_knobWrap addSublayer:_knobArc];
        [_knobWrap addSublayer:_sunIcon];
        [_knobWrap addSublayer:_moonIcon];
    }
    return self;
}

- (void)layoutForSize:(CGSize)size {
    CGFloat w = size.width, h = size.height;
    if (w < 18 || h < 10) return;
    CGRect b = CGRectMake(0, 0, w, h);
    CGFloat d = h * 0.94;
    CGFloat th = h * 0.66;
    if (d > w - 2) { d = w - 2; th = d * 0.70; }
    CGFloat cr = th / 2.0;
    CGRect cap = CGRectMake(0, (h - th) / 2.0, w, th);
    self.knobD = d;
    self.capsuleH = th;

    diFXSetFrame(self.capsuleShadow, b);
    diFXSetPath(self.capsuleShadow, diFXRounded(CGRectInset(cap, 0.5, 0.5), cr));
    self.capsuleGrad.frame = cap;
    self.capsuleGrad.cornerRadius = cr;
    self.capsuleTop.frame = cap;
    self.capsuleTop.cornerRadius = cr;
    diFXSetFrame(self.capsuleRim, b);
    diFXSetPath(self.capsuleRim, diFXRounded(CGRectInset(cap, 0.55, 0.55), cr - 0.55));
    self.capsuleRim.lineWidth = MAX(0.9, th * 0.035);

    diFXSetFrame(self.capsuleGlow, b);
    self.capsuleGlow.path = diFXRounded(CGRectInset(cap, -0.5, -0.5), cr + 0.5).CGPath;
    self.capsuleGlow.lineWidth = MAX(3.0, h * 0.22);
    self.capsuleGlow.shadowColor = [UIColor whiteColor].CGColor;
    self.capsuleGlow.shadowOpacity = 0.55f;
    self.capsuleGlow.shadowRadius = MAX(4.0, h * 0.28);
    self.capsuleGlow.shadowOffset = CGSizeZero;

    diFXSetBounds(self.knobWrap, CGRectMake(0, 0, d, d));
    CGFloat ringD = d * 1.32;
    diFXSetFrame(self.knobRing, CGRectMake((d - ringD) / 2.0, (d - ringD) / 2.0, ringD, ringD));
    diFXSetPath(self.knobRing, [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, ringD, ringD)]);
    diFXSetFrame(self.knobShadow, CGRectMake(0, 0, d, d));
    diFXSetPath(self.knobShadow, [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0, 0, d, d), 0.6, 0.6)]);
    self.knobGrad.frame = CGRectMake(0, 0, d, d);
    self.knobGrad.cornerRadius = d / 2.0;
    diFXSetFrame(self.knobRim, CGRectMake(0, 0, d, d));
    diFXSetPath(self.knobRim, [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0, 0, d, d), 0.55, 0.55)]);
    self.knobRim.lineWidth = MAX(1.0, d * 0.028);

    /* 玻璃上缘高光弧 (左上 140 度) */
    diFXSetFrame(self.knobArc, CGRectMake(0, 0, d, d));
    CGFloat ar = d / 2.0 - d * 0.075;
    UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:CGPointMake(d / 2.0, d / 2.0) radius:ar
                                                     startAngle:(CGFloat)M_PI * 1.06 endAngle:(CGFloat)M_PI * 1.72 clockwise:YES];
    diFXSetPath(self.knobArc, arc);
    self.knobArc.lineWidth = MAX(1.1, d * 0.034);

    diFXSetFrame(self.sunIcon, CGRectMake(0, 0, d, d));
    diFXSetPath(self.sunIcon, diFXSunSolidPath(d));
    diFXSetFrame(self.moonIcon, CGRectMake(0, 0, d, d));
    diFXSetPath(self.moonIcon, diFXMoonSolidPath(d));

    CGFloat fs = MAX(7.0, th * 0.46);
    UIFont *fSemi = [UIFont systemFontOfSize:fs weight:UIFontWeightSemibold];
    UIFont *fMed = [UIFont systemFontOfSize:fs weight:UIFontWeightMedium];
    self.lightText.fontSize = fs;
    self.lightText.font = (__bridge CFTypeRef)fSemi;
    self.darkText.fontSize = fs;
    self.darkText.font = (__bridge CFTypeRef)fMed;

    self.builtSize = size;
}

- (void)applyBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion transition:(double)transition {
    CGFloat w = bounds.size.width, h = bounds.size.height;
    if (w < 18 || h < 10) { self.hasState = NO; return; }
    BOOL sizeChanged = !CGSizeEqualToSize(self.builtSize, bounds.size);
    if (sizeChanged) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.root.frame = bounds;
        [CATransaction commit];
        [self layoutForSize:bounds.size];
    }
    BOOL changed = self.hasState && (on != self.lastOn);
    CFTimeInterval dur = (transition > 0.001) ? diFXClamp(transition, 0.12, 0.6) : 0.34;
    if (!changed) dur = 0.0;

    CGFloat d = self.knobD, th = self.capsuleH;
    CGFloat kx = on ? (d / 2.0) : (w - d / 2.0);
    CGFloat ky = h / 2.0;

    /* 胶囊颜色 */
    NSArray *capCols = on
        ? @[(id)diFXC(1.0, 1.0, 1.0, 0.96).CGColor, (id)diFXC(0.91, 0.91, 0.93, 0.86).CGColor, (id)diFXC(0.78, 0.78, 0.82, 0.86).CGColor]
        : @[(id)diFXC(0.215, 0.215, 0.245, 0.98).CGColor, (id)diFXC(0.12, 0.12, 0.14, 0.98).CGColor, (id)diFXC(0.06, 0.06, 0.075, 0.98).CGColor];
    diFXAnimGradientColors(self.capsuleGrad, capCols, dur);
    self.capsuleGrad.colors = capCols;
    self.capsuleGrad.locations = @[@0.0, @0.55, @1.0];
    UIColor *rimCol = on ? diFXC(1, 1, 1, 0.92) : diFXC(1, 1, 1, 0.16);
    UIColor *oldRim = [UIColor colorWithCGColor:self.capsuleRim.strokeColor] ?: rimCol;
    diFXAnimColor(self.capsuleRim, @"strokeColor", (id)oldRim.CGColor, (id)rimCol.CGColor, dur);
    diFXDisableActions(^{ self.capsuleRim.strokeColor = rimCol.CGColor; });
    self.capsuleTop.opacity = on ? 1.0f : 0.22f;
    self.capsuleGlow.opacity = on ? 0.85f : 0.22f;
    self.capsuleGlow.strokeColor = (on ? diFXC(1, 1, 1, 0.16) : diFXC(1, 1, 1, 0.06)).CGColor;
    self.capsuleShadow.shadowOpacity = on ? 0.26f : 0.5f;

    /* 文字 */
    diFXAnimOpacity(self.lightText, on ? 1.0 : 0.0, dur);
    diFXAnimOpacity(self.darkText, on ? 0.0 : 1.0, dur);
    CGFloat textH = MAX(7.0, self.lightText.fontSize) * 1.30;
    CGFloat ty = (h - textH) / 2.0;
    CGRect lf, df;
    if (on) {
        CGFloat x0 = d * 0.88;
        lf = CGRectMake(x0, ty, MAX(4.0, w - x0 - th * 0.16), textH);
        df = CGRectMake(th * 0.16, ty, MAX(4.0, w - d * 0.88 - th * 0.16), textH);
    } else {
        CGFloat x0 = th * 0.16;
        df = CGRectMake(x0, ty, MAX(4.0, w - d * 0.88 - x0), textH);
        lf = CGRectMake(x0 + d * 0.70, ty, MAX(4.0, w - d * 0.88 - x0), textH);
    }
    CGFloat shift = (dur > 0.001) ? (on ? -1.0 : 1.0) * d * 0.12 : 0.0;
    lf.origin.x += shift;
    df.origin.x -= shift;
    diFXDisableActions(^{
        self.lightText.frame = lf;
        self.darkText.frame = df;
        self.lightText.foregroundColor = [UIColor whiteColor].CGColor;
        self.darkText.foregroundColor = [UIColor colorWithWhite:1 alpha:0.72].CGColor;
    });

    /* 旋钮颜色 */
    NSArray *knobCols = on
        ? @[(id)diFXC(1.0, 1.0, 1.0, 0.66).CGColor, (id)diFXC(0.93, 0.93, 0.95, 0.30).CGColor, (id)diFXC(0.74, 0.74, 0.79, 0.52).CGColor]
        : @[(id)diFXC(0.28, 0.28, 0.32, 0.94).CGColor, (id)diFXC(0.15, 0.15, 0.17, 0.97).CGColor, (id)diFXC(0.045, 0.045, 0.055, 0.99).CGColor];
    diFXAnimGradientColors(self.knobGrad, knobCols, dur);
    self.knobGrad.locations = @[@0.0, @0.52, @1.0];
    UIColor *kRim = on ? diFXC(1, 1, 1, 0.95) : diFXC(1, 1, 1, 0.30);
    UIColor *oldK = [UIColor colorWithCGColor:self.knobRim.strokeColor] ?: kRim;
    diFXAnimColor(self.knobRim, @"strokeColor", (id)oldK.CGColor, (id)kRim.CGColor, dur);
    diFXDisableActions(^{ self.knobRim.strokeColor = kRim.CGColor; });
    self.knobArc.strokeColor = (on ? diFXC(1, 1, 1, 0.90) : diFXC(1, 1, 1, 0.34)).CGColor;
    self.knobRing.strokeColor = (on ? diFXC(1, 1, 1, 0.34) : diFXC(1, 1, 1, 0.20)).CGColor;
    self.knobRing.shadowColor = [UIColor whiteColor].CGColor;
    self.knobRing.shadowOpacity = on ? 0.45f : 0.20f;
    self.knobRing.shadowRadius = MAX(3.0, d * 0.10);
    self.knobRing.shadowOffset = CGSizeZero;
    self.knobShadow.shadowOpacity = on ? 0.30f : 0.50f;

    /* 图标 */
    diFXAnimOpacity(self.sunIcon, on ? 1.0 : 0.0, dur);
    diFXAnimOpacity(self.moonIcon, on ? 0.0 : 1.0, dur);

    /* 动效 */
    if (!self.hasState || sizeChanged) {
        diFXDisableActions(^{
            self.knobWrap.position = CGPointMake(kx, ky);
        });
    } else if (changed) {
        diFXAnimSpringPosition(self.knobWrap, CGPointMake(kx, ky), dur, @"fxKnobMove");
        CAKeyframeAnimation *kf = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        kf.values = @[@1.0, @0.93, @1.04, @1.0];
        kf.duration = MAX(0.34, dur);
        kf.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.knobWrap addAnimation:kf forKey:@"fxKnobSquash"];
        /* 外圈光环扩散 */
        CABasicAnimation *ring = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        ring.fromValue = @(0.78);
        ring.toValue = @(1.06);
        ring.duration = 0.5;
        ring.autoreverses = YES;
        ring.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [self.knobRing addAnimation:ring forKey:@"fxRingPulse"];
    }

    self.root.opacity = enabled ? 1.0f : 0.45f;
    self.lastOn = on;
    self.hasState = YES;
}
@end

/* ============================ 挂载 / 卸载 ============================ */
static char kDIFXArtKey;

static DIFXArtBase *diFXArtForLayer(CALayer *layer) {
    return objc_getAssociatedObject(layer, &kDIFXArtKey);
}

static void diFXSceneRemove(CALayer *layer) {
    if (!layer) return;
    DIFXArtBase *art = diFXArtForLayer(layer);
    if (!art) return;
    @try { [art remove]; } @catch (NSException *e) { }
    objc_setAssociatedObject(layer, &kDIFXArtKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void diFXSceneApply(CALayer *layer, long theme, CGRect bounds, BOOL on, BOOL enabled, BOOL motion, double transition) {
    if (!layer) return;
    if (theme != kDIFXThemeParticle && theme != kDIFXThemeGlass) {
        diFXSceneRemove(layer);
        return;
    }
    NSInteger style = (theme == kDIFXThemeParticle) ? 1 : 2;
    DIFXArtBase *art = diFXArtForLayer(layer);
    if (!art || art.style != style) {
        if (art) { @try { [art remove]; } @catch (NSException *e) { } }
        art = (style == 1) ? [[DIFXParticleArt alloc] initWithStyle:style]
                           : [[DIFXGlassArt alloc] initWithStyle:style];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        art.root.frame = bounds;
        objc_setAssociatedObject(layer, &kDIFXArtKey, art, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [layer addSublayer:art.root];
        [CATransaction commit];
    }
    if (layer.sublayers.lastObject != art.root) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer addSublayer:art.root];
        [CATransaction commit];
    }
    [art applyBounds:bounds on:on enabled:enabled motion:motion transition:transition];
}

/* ============================ 场景方法 Hook ============================ */
typedef void (*diFXSceneUpdateFn)(id, SEL, CALayer *, CGRect, long, BOOL, BOOL, BOOL, double, BOOL, BOOL, double);
static CFMutableDictionaryRef gDIFXOrigIMPs;   /* Class* -> IMP as intptr */
static NSMutableSet<NSString *> *gDIFXLogged;  /* 去重日志 */

static void diFXSceneUpdateHook(id self, SEL _cmd, CALayer *layer, CGRect bounds, long theme,
                                BOOL on, BOOL rtl, BOOL enabled, double scale,
                                BOOL motion, BOOL rotate, double transition) {
    if (theme == kDIFXThemeParticle || theme == kDIFXThemeGlass) {
        @try {
            diFXSceneApply(layer, theme, bounds, on, enabled, motion, transition);
        } @catch (NSException *e) {
            diFXLog(@"apply exception %@: %@", e.name, e.reason);
        }
        return;
    }
    @try { diFXSceneRemove(layer); } @catch (NSException *e) { }
    IMP orig = NULL;
    if (gDIFXOrigIMPs) {
        for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
            intptr_t v = 0;
            if (CFDictionaryGetValueIfPresent(gDIFXOrigIMPs, (__bridge const void *)c, (const void **)&v)) {
                orig = (IMP)v;
                break;
            }
        }
    }
    if (orig) {
        ((diFXSceneUpdateFn)orig)(self, _cmd, layer, bounds, theme, on, rtl, enabled, scale, motion, rotate, transition);
    }
}

static Method diFXOwnMethod(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    Method found = NULL;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == sel) { found = list[i]; break; }
    }
    if (list) free(list);
    return found;
}

static void diFXHookClass(Class c, SEL sSel, int *changed) {
    if (!c) return;
    @try {
        Method m = diFXOwnMethod(c, sSel);
        if (!m) return;
        IMP cur = method_getImplementation(m);
        if (cur == (IMP)diFXSceneUpdateHook) return;
        intptr_t old = (intptr_t)cur;
        CFDictionarySetValue(gDIFXOrigIMPs, (__bridge const void *)c, (const void *)old);
        method_setImplementation(m, (IMP)diFXSceneUpdateHook);
        (*changed)++;
        const char *name = class_getName(c);
        NSString *key = [NSString stringWithFormat:@"%p:%s", c, name ? name : "?"];
        if (![gDIFXLogged containsObject:key]) {
            [gDIFXLogged addObject:key];
            diFXLog(@"hooked %s @ %p", name ? name : "?", c);
        }
    } @catch (NSException *e) { }
}

__attribute__((visibility("default")))
void diFXInstallSceneHooks(void) {
    static SEL sSel = NULL;
    if (!sSel) sSel = NSSelectorFromString(@"updateInLayer:bounds:theme:on:rtl:enabled:scale:motion:rotate:transition:");
    if (!gDIFXOrigIMPs) {
        gDIFXOrigIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXLogged = [NSMutableSet set];
    }
    int changed = 0;

    /* 1) 所有已注册的 SaoqiangSwitchArt* 类（含 dylib 与 prefs bundle 各自副本） */
    int total = objc_getClassList(NULL, 0);
    if (total > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)total);
        if (classes) {
            total = objc_getClassList(classes, total);
            for (int i = 0; i < total; i++) {
                Class c = classes[i];
                const char *name = class_getName(c);
                if (!name || strncmp(name, "SaoqiangSwitchArt", 17) != 0) continue;
                diFXHookClass(c, sSel, &changed);
            }
            free(classes);
        }
    }
    /* 2) 直接遍历已加载 image, 用 dlsym 取各 image 自己的类符号,
          防止重名类在 runtime 中只暴露一个 class 对象时漏掉 prefs bundle 的副本 */
    static const char *kSceneClassNames[] = {
        "OBJC_CLASS_$_SaoqiangSwitchArtAnimeScene",
        "OBJC_CLASS_$_SaoqiangSwitchArtJellyDayNightScene",
        "OBJC_CLASS_$_SaoqiangSwitchArtSharinganScene",
        "OBJC_CLASS_$_SaoqiangSwitchArtReferenceScene"
    };
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t i = 0; i < imageCount; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, "SaoqiangSwitchArt")) continue;
        void *handle = dlopen(path, RTLD_LAZY | RTLD_NOLOAD);
        if (!handle) continue;
        for (int k = 0; k < 4; k++) {
            Class c = (__bridge Class)dlsym(handle, kSceneClassNames[k]);
            if (c) diFXHookClass(c, sSel, &changed);
        }
    }
    if (changed > 0) diFXLog(@"install done changed=%d", changed);
}

__attribute__((visibility("default")))
long diFXDebugThemeForIndex(long idx) {
    return (idx == kDIFXThemeParticle || idx == kDIFXThemeGlass) ? 1 : 0;
}

/* ============================ 初始化 ============================ */
__attribute__((constructor)) static void diFXInit(void) {
    @try {
        diFXLog(@"loaded pid=%d", getpid());
        dispatch_async(dispatch_get_main_queue(), ^{ diFXInstallSceneHooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ diFXInstallSceneHooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ diFXInstallSceneHooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ diFXInstallSceneHooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ diFXInstallSceneHooks(); });
    } @catch (NSException *e) { }
}
