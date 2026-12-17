// 漂流岛 DISwitchFX —— 全局开关的额外两套开关效果(来自用户视频)
// 1) 粒子昼夜开关: 圆角方形滑块 + 太阳/月亮图标 + 橙/蓝外发光 + 切换粒子爆散
// 2) 光影昼夜开关(玻璃胶囊 Light/Dark): 磨砂玻璃旋钮 + 外圈光环 + Light/Dark 文字
// 仅在 com.abgg332.driftisland 的 GlobalSwitchStyle 为 1/2 时接管 UISwitch 外观;
// 为 0 时完全不干预(仍由内嵌的骚强动态开关渲染)。
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <notify.h>
#import <substrate.h>
#import <math.h>
#import <stdarg.h>
#import <unistd.h>

static NSString *const kDIDomain = @"com.abgg332.driftisland";
static NSString *const kDIStyleKey = @"GlobalSwitchStyle";
static NSString *const kDIStyleNotify = @"com.abgg332.driftisland.switchfx";

static void diFXLog(NSString *fmt, ...) {
    @try {
        va_list ap;
        va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm:ss";
        NSString *line = [NSString stringWithFormat:@"[%@] [FX] %@\n", [df stringFromDate:[NSDate date]], msg];
        NSString *path = @"/var/mobile/Library/Logs/driftisland-fx.log";
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [d writeToFile:path atomically:NO];
        } else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:d];
                [fh closeFile];
            }
        }
    } @catch (NSException *e) { }
}

static NSInteger gDIFXStyleCached = 0;
static CFTimeInterval gDIFXStyleLast = 0;

static void diFXResetStyleCache(void) {
    gDIFXStyleLast = 0;
}

static NSInteger diFXReadStyle(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gDIFXStyleLast > 0.25 || now < gDIFXStyleLast) {
        gDIFXStyleLast = now;
        id v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)kDIStyleKey,
                                                           (__bridge CFStringRef)kDIDomain));
        NSInteger s = [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
        if (s < 0 || s > 2) s = 0;
        gDIFXStyleCached = s;
    }
    return gDIFXStyleCached;
}

static UIColor *diFXColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static void diFXAnimateColor(CALayer *layer, NSString *keyPath, id oldVal, id newVal, CFTimeInterval dur) {
    if (!layer || !keyPath || !newVal) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer setValue:newVal forKeyPath:keyPath];
    [CATransaction commit];
    if (oldVal && dur > 0.001) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:keyPath];
        a.fromValue = oldVal;
        a.toValue = newVal;
        a.duration = dur;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [layer addAnimation:a forKey:[keyPath stringByAppendingString:@"FxAnim"]];
    }
}

static void diFXAnimateOpacity(CALayer *layer, CGFloat oldV, CGFloat newV, CFTimeInterval dur) {
    if (!layer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.opacity = (float)newV;
    [CATransaction commit];
    if (dur > 0.001) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @(oldV);
        a.toValue = @(newV);
        a.duration = dur;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [layer addAnimation:a forKey:@"opacityFxAnim"];
    }
}

/* ============================ 基类 ============================ */
@interface DIFXBaseView : UIView
@property (nonatomic, assign) NSInteger styleId;
@property (nonatomic, assign) BOOL isOn;
@property (nonatomic, assign) CGSize lastSize;
- (void)syncOn:(BOOL)on animated:(BOOL)animated;
- (void)didLayoutSize:(CGSize)size;
@end

@implementation DIFXBaseView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.layer.masksToBounds = NO;
    }
    return self;
}
- (void)syncOn:(BOOL)on animated:(BOOL)animated {
    self.isOn = on;
    if (!CGSizeEqualToSize(self.lastSize, self.bounds.size)) {
        self.lastSize = self.bounds.size;
        [self didLayoutSize:self.bounds.size];
    }
}
- (void)didLayoutSize:(CGSize)size { }
@end

/* ==================== 样式 1: 粒子昼夜开关 ==================== */
@interface DIFXDayNightView : DIFXBaseView
@property (nonatomic, strong) CAShapeLayer *track;
@property (nonatomic, strong) CAShapeLayer *rimGlow;
@property (nonatomic, strong) CAShapeLayer *thumb;
@property (nonatomic, strong) CAShapeLayer *sunIcon;
@property (nonatomic, strong) CAShapeLayer *moonIcon;
@property (nonatomic, strong) CAShapeLayer *starA;
@property (nonatomic, strong) CAShapeLayer *starB;
@property (nonatomic, assign) CGFloat thumbSize;
@property (nonatomic, assign) BOOL built;
@end

@implementation DIFXDayNightView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _track = [CAShapeLayer layer];
        _rimGlow = [CAShapeLayer layer];
        _thumb = [CAShapeLayer layer];
        _sunIcon = [CAShapeLayer layer];
        _moonIcon = [CAShapeLayer layer];
        _starA = [CAShapeLayer layer];
        _starB = [CAShapeLayer layer];
        [self.layer addSublayer:_track];
        [self.layer addSublayer:_rimGlow];
        [self.layer addSublayer:_thumb];
        [_thumb addSublayer:_sunIcon];
        [_thumb addSublayer:_moonIcon];
        [_thumb addSublayer:_starA];
        [_thumb addSublayer:_starB];
        _track.fillColor = diFXColor(0.96, 0.96, 0.97, 1).CGColor;
        _track.strokeColor = diFXColor(0.88, 0.88, 0.90, 1).CGColor;
        _track.lineWidth = 0.8;
        _rimGlow.fillColor = [UIColor clearColor].CGColor;
        _rimGlow.strokeColor = diFXColor(1.0, 0.65, 0.22, 1).CGColor;
        _rimGlow.lineWidth = 1.2;
        _rimGlow.shadowColor = diFXColor(1.0, 0.62, 0.16, 1).CGColor;
        _rimGlow.shadowOpacity = 0.95f;
        _rimGlow.shadowRadius = 5.0;
        _rimGlow.shadowOffset = CGSizeZero;
        _thumb.fillColor = [UIColor whiteColor].CGColor;
        _thumb.shadowColor = [UIColor blackColor].CGColor;
        _thumb.shadowOpacity = 0.18f;
        _thumb.shadowRadius = 2.5;
        _thumb.shadowOffset = CGSizeMake(0, 1.5);
        _sunIcon.fillColor = diFXColor(0.58, 0.58, 0.62, 1).CGColor;
        _sunIcon.strokeColor = diFXColor(0.58, 0.58, 0.62, 1).CGColor;
        _sunIcon.fillRule = kCAFillRuleNonZero;
        _moonIcon.fillColor = diFXColor(0.96, 0.96, 0.98, 1).CGColor;
        _moonIcon.fillRule = kCAFillRuleEvenOdd;
        _moonIcon.strokeColor = [UIColor clearColor].CGColor;
        _starA.fillColor = diFXColor(0.96, 0.96, 0.98, 1).CGColor;
        _starB.fillColor = diFXColor(0.96, 0.96, 0.98, 1).CGColor;
        _sunIcon.frame = self.bounds;
        _moonIcon.frame = self.bounds;
        _starA.frame = self.bounds;
        _starB.frame = self.bounds;
        _moonIcon.opacity = 0;
        _starA.opacity = 0;
        _starB.opacity = 0;
    }
    return self;
}

- (void)didLayoutSize:(CGSize)size {
    CGFloat w = size.width, h = size.height;
    if (w < 10 || h < 8) return;
    CGRect b = CGRectMake(0, 0, w, h);
    /* 3.2.35: 轨道铺满整个 bounds, 完全盖住系统 UISwitch 的底层绘制 */
    CGRect trackRect = b;
    CGFloat tr = trackRect.size.height / 2.0;
    UIBezierPath *tp = [UIBezierPath bezierPathWithRoundedRect:trackRect cornerRadius:tr];
    self.track.frame = b;
    self.track.path = tp.CGPath;
    self.rimGlow.frame = b;
    self.rimGlow.path = tp.CGPath;

    CGFloat ts = h - 4.0;
    if (ts < 6) ts = h * 0.8;
    self.thumbSize = ts;
    CGFloat cr = ts * 0.30;
    self.thumb.bounds = CGRectMake(0, 0, ts, ts);
    self.thumb.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, ts, ts) cornerRadius:cr].CGPath;

    /* 图标绘制在 thumb 局部坐标系 */
    CGRect tb = CGRectMake(0, 0, ts, ts);
    CGFloat c = ts / 2.0;
    /* 太阳: 圆点 + 8 根短射线 */
    UIBezierPath *sun = [UIBezierPath bezierPath];
    CGFloat coreR = ts * 0.105;
    [sun appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - coreR, c - coreR, coreR * 2, coreR * 2)]];
    CGFloat rayInner = ts * 0.185, rayOuter = ts * 0.27;
    for (int i = 0; i < 8; i++) {
        CGFloat ang = (CGFloat)i * (CGFloat)M_PI / 4.0;
        UIBezierPath *ray = [UIBezierPath bezierPath];
        [ray moveToPoint:CGPointMake(c + cos(ang) * rayInner, c + sin(ang) * rayInner)];
        [ray addLineToPoint:CGPointMake(c + cos(ang) * rayOuter, c + sin(ang) * rayOuter)];
        ray.lineWidth = MAX(0.9, ts * 0.05);
        ray.lineCapStyle = kCGLineCapRound;
        [sun appendPath:ray];
    }
    self.sunIcon.frame = tb;
    self.sunIcon.path = sun.CGPath;
    self.sunIcon.lineWidth = MAX(0.9, ts * 0.05);
    self.sunIcon.lineCap = kCALineCapRound;

    /* 月亮: 外圆减内圆(偏移) + 两颗小星 */
    UIBezierPath *moon = [UIBezierPath bezierPath];
    CGFloat mr = ts * 0.215;
    [moon appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - mr, c - mr, mr * 2, mr * 2)]];
    CGFloat ox = mr * 0.48, oy = -mr * 0.32;
    UIBezierPath *cut = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c + ox - mr * 0.92, c + oy - mr * 0.92, mr * 1.84, mr * 1.84)];
    [moon appendPath:cut];
    moon.usesEvenOddFillRule = YES;
    self.moonIcon.frame = tb;
    self.moonIcon.path = moon.CGPath;

    CGFloat sr = MAX(0.7, ts * 0.045);
    self.starA.frame = tb;
    self.starA.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c + ts * 0.19 - sr, c - ts * 0.21 - sr, sr * 2, sr * 2)].CGPath;
    self.starB.frame = tb;
    self.starB.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c + ts * 0.04 - sr * 0.8, c - ts * 0.30 - sr * 0.8, sr * 1.6, sr * 1.6)].CGPath;

    self.built = YES;
    self.lastSize = size;
    [self applyStateAnimated:NO];
}

- (CGPoint)thumbCenterForOn:(BOOL)on {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat ts = self.thumbSize > 0 ? self.thumbSize : h - 4.0;
    CGFloat margin = 2.0;
    CGFloat x = on ? (w - ts - margin + ts / 2.0) : (margin + ts / 2.0);
    return CGPointMake(x, h / 2.0);
}

- (void)applyStateAnimated:(BOOL)animated {
    if (!self.built) return;
    BOOL on = self.isOn;
    CFTimeInterval dur = animated ? 0.32 : 0;

    /* 颜色 */
    UIColor *trackFill = on ? diFXColor(0.965, 0.965, 0.975, 1) : diFXColor(0.075, 0.072, 0.090, 1);
    UIColor *trackStroke = on ? diFXColor(0.88, 0.88, 0.90, 1) : diFXColor(0.18, 0.18, 0.21, 1);
    UIColor *thumbFill = on ? diFXColor(1, 1, 1, 1) : diFXColor(0.20, 0.20, 0.225, 1);
    UIColor *thumbStroke = on ? diFXColor(0.90, 0.90, 0.92, 1) : diFXColor(0.28, 0.28, 0.31, 1);
    UIColor *accent = on ? diFXColor(1.0, 0.66, 0.20, 1) : diFXColor(0.42, 0.49, 1.0, 1);
    UIColor *sunCol = diFXColor(0.56, 0.56, 0.60, 1);
    UIColor *moonCol = diFXColor(0.96, 0.96, 0.99, 1);

    id oldTrackFill = (id)self.track.fillColor;
    id oldTrackStroke = (id)self.track.strokeColor;
    diFXAnimateColor(self.track, @"fillColor", oldTrackFill, (id)trackFill.CGColor, dur);
    diFXAnimateColor(self.track, @"strokeColor", oldTrackStroke, (id)trackStroke.CGColor, dur);

    id oldThumbFill = (id)self.thumb.fillColor;
    diFXAnimateColor(self.thumb, @"fillColor", oldThumbFill, (id)thumbFill.CGColor, dur);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.thumb.borderColor = thumbStroke.CGColor;
    self.thumb.borderWidth = 0.8;
    [CATransaction commit];

    id oldGlowStroke = (id)self.rimGlow.strokeColor;
    diFXAnimateColor(self.rimGlow, @"strokeColor", oldGlowStroke, (id)accent.CGColor, dur);
    self.rimGlow.shadowColor = accent.CGColor;
    self.rimGlow.opacity = on ? 0.75f : 0.95f;
    self.thumb.shadowColor = accent.CGColor;
    self.thumb.shadowOpacity = on ? 0.55f : 0.75f;
    self.thumb.shadowRadius = on ? 4.5 : 5.0;
    self.thumb.shadowOffset = on ? CGSizeMake(1.5, 2.0) : CGSizeMake(-1.0, -1.0);

    diFXAnimateColor(self.sunIcon, @"fillColor", (id)self.sunIcon.fillColor, (id)sunCol.CGColor, dur);
    diFXAnimateColor(self.sunIcon, @"strokeColor", (id)self.sunIcon.strokeColor, (id)sunCol.CGColor, dur);
    diFXAnimateColor(self.moonIcon, @"fillColor", (id)self.moonIcon.fillColor, (id)moonCol.CGColor, dur);
    diFXAnimateColor(self.starA, @"fillColor", (id)self.starA.fillColor, (id)moonCol.CGColor, dur);
    diFXAnimateColor(self.starB, @"fillColor", (id)self.starB.fillColor, (id)moonCol.CGColor, dur);

    CGFloat oldSunOp = self.sunIcon.opacity;
    diFXAnimateOpacity(self.sunIcon, oldSunOp, on ? 1.0 : 0.0, dur);
    CGFloat oldMoonOp = self.moonIcon.opacity;
    diFXAnimateOpacity(self.moonIcon, oldMoonOp, on ? 0.0 : 1.0, dur);
    diFXAnimateOpacity(self.starA, self.starA.opacity, on ? 0.0 : 1.0, dur);
    diFXAnimateOpacity(self.starB, self.starB.opacity, on ? 0.0 : 1.0, dur);

    /* 滑块位置 */
    CGPoint target = [self thumbCenterForOn:on];
    CGPoint from = self.thumb.position;
    if (CGPointEqualToPoint(from, CGPointZero)) from = target;
    if (animated && !CGPointEqualToPoint(from, target)) {
        CASpringAnimation *sp = [CASpringAnimation animationWithKeyPath:@"position"];
        sp.fromValue = [NSValue valueWithCGPoint:from];
        sp.toValue = [NSValue valueWithCGPoint:target];
        sp.duration = 0.42;
        sp.damping = 16.0;
        sp.stiffness = 220.0;
        sp.mass = 1.0;
        sp.initialVelocity = 0.0;
        [self.thumb removeAnimationForKey:@"thumbMove"];
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        self.thumb.position = target;
        [CATransaction commit];
        [self.thumb addAnimation:sp forKey:@"thumbMove"];
    } else {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        self.thumb.position = target;
        [CATransaction commit];
    }
}

- (void)spawnParticles {
    BOOL on = self.isOn;
    CGPoint center = self.thumb.position;
    if (CGPointEqualToPoint(center, CGPointZero)) center = [self thumbCenterForOn:on];
    UIColor *accent = on ? diFXColor(1.0, 0.66, 0.20, 1) : diFXColor(0.45, 0.52, 1.0, 1);
    NSInteger count = 14;
    for (NSInteger i = 0; i < count; i++) {
        CAShapeLayer *dot = [CAShapeLayer layer];
        CGFloat sz = (i % 3 == 0) ? 2.2 : 1.5;
        dot.bounds = CGRectMake(0, 0, sz, sz);
        dot.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, sz, sz)].CGPath;
        dot.frame = CGRectMake(center.x - sz / 2.0, center.y - sz / 2.0, sz, sz);
        dot.fillColor = ((i % 4) == 0) ? [UIColor whiteColor].CGColor : accent.CGColor;
        dot.opacity = 0;
        [self.layer insertSublayer:dot above:self.thumb];

        CGFloat ang = ((CGFloat)i / (CGFloat)count) * (CGFloat)M_PI * 2.0 + (CGFloat)(i % 2) * 0.25;
        CGFloat dist = 8.0 + (CGFloat)(i % 4) * 3.2 + (on ? 1.5 : 0.0);
        CGPoint end = CGPointMake(center.x + cos(ang) * dist, center.y + sin(ang) * dist * 0.85);

        CAAnimationGroup *grp = [CAAnimationGroup animation];
        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue = [NSValue valueWithCGPoint:center];
        move.toValue = [NSValue valueWithCGPoint:end];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(1.0);
        fade.toValue = @(0.0);
        CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        scale.fromValue = @(1.0);
        scale.toValue = @(0.25);
        grp.animations = @[move, fade, scale];
        grp.duration = 0.5 + (double)(i % 3) * 0.08;
        grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        grp.fillMode = kCAFillModeForwards;
        grp.removedOnCompletion = YES;
        dot.position = end;
        dot.opacity = 0;
        [dot addAnimation:grp forKey:@"burst"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [dot removeFromSuperlayer];
        });
    }
}

- (void)syncOn:(BOOL)on animated:(BOOL)animated {
    BOOL changed = (on != self.isOn);
    [super syncOn:on animated:animated];
    if (!self.built) return;
    [self applyStateAnimated:(animated && changed)];
    if (animated && changed) {
        [self spawnParticles];
        /* 发光圈脉冲 */
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @(0.25);
        pulse.toValue = @(self.isOn ? 0.75 : 0.95);
        pulse.duration = 0.45;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [self.rimGlow addAnimation:pulse forKey:@"glowPulse"];
    }
}
@end

static inline CGFloat diFXLeftPt(CGFloat d, CGFloat w) {
    CGFloat v = 1.0 + d * 0.94;
    return v < w ? v : w - 4.0;
}

/* ==================== 样式 2: 光影昼夜(玻璃胶囊) ==================== */
@interface DIFXGlassView : DIFXBaseView
@property (nonatomic, strong) CAShapeLayer *shadowLayer;
@property (nonatomic, strong) CAGradientLayer *track;
@property (nonatomic, strong) CALayer *knobGroup;
@property (nonatomic, strong) CAGradientLayer *knob;
@property (nonatomic, strong) CAShapeLayer *halo;
@property (nonatomic, strong) CAShapeLayer *sunIcon;
@property (nonatomic, strong) CAShapeLayer *moonIcon;
@property (nonatomic, strong) UILabel *lightLabel;
@property (nonatomic, strong) UILabel *darkLabel;
@property (nonatomic, assign) BOOL built;
@end

@implementation DIFXGlassView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _shadowLayer = [CAShapeLayer layer];
        _shadowLayer.fillColor = [UIColor blackColor].CGColor;
        _shadowLayer.shadowColor = [UIColor blackColor].CGColor;
        _shadowLayer.shadowOpacity = 0.32f;
        _shadowLayer.shadowRadius = 3.0;
        _shadowLayer.shadowOffset = CGSizeMake(0, 1.5);

        _track = [CAGradientLayer layer];
        _track.startPoint = CGPointMake(0.5, 0);
        _track.endPoint = CGPointMake(0.5, 1);

        _knobGroup = [CALayer layer];
        _knobGroup.masksToBounds = NO;
        _halo = [CAShapeLayer layer];
        _halo.fillColor = [UIColor clearColor].CGColor;
        _halo.strokeColor = diFXColor(1, 1, 1, 0.35).CGColor;
        _halo.lineWidth = 0.9;
        _halo.shadowColor = diFXColor(1, 1, 1, 0.45).CGColor;
        _halo.shadowOpacity = 0.5f;
        _halo.shadowRadius = 2.5;
        _halo.shadowOffset = CGSizeZero;

        _knob = [CAGradientLayer layer];
        _knob.startPoint = CGPointMake(0.2, 0);
        _knob.endPoint = CGPointMake(0.8, 1);
        _knob.borderWidth = 0.8;
        _knob.shadowColor = [UIColor blackColor].CGColor;
        _knob.shadowOpacity = 0.22f;
        _knob.shadowRadius = 3.0;
        _knob.shadowOffset = CGSizeMake(0, 1.2);

        _sunIcon = [CAShapeLayer layer];
        _sunIcon.fillColor = [UIColor whiteColor].CGColor;
        _sunIcon.strokeColor = [UIColor whiteColor].CGColor;
        _sunIcon.lineCap = kCALineCapRound;
        _sunIcon.fillRule = kCAFillRuleNonZero;

        _moonIcon = [CAShapeLayer layer];
        _moonIcon.fillColor = [UIColor whiteColor].CGColor;
        _moonIcon.fillRule = kCAFillRuleEvenOdd;
        _moonIcon.strokeColor = [UIColor clearColor].CGColor;
        _moonIcon.shadowColor = [UIColor whiteColor].CGColor;
        _moonIcon.shadowOpacity = 0.75f;
        _moonIcon.shadowRadius = 3.5;
        _moonIcon.shadowOffset = CGSizeZero;
        _moonIcon.opacity = 0;

        _lightLabel = [[UILabel alloc] init];
        _lightLabel.text = @"Light";
        _lightLabel.textColor = [UIColor whiteColor];
        _lightLabel.font = [UIFont systemFontOfSize:7.5 weight:UIFontWeightSemibold];
        _lightLabel.textAlignment = NSTextAlignmentCenter;
        _lightLabel.backgroundColor = [UIColor clearColor];
        _lightLabel.alpha = 1.0;

        _darkLabel = [[UILabel alloc] init];
        _darkLabel.text = @"Dark";
        _darkLabel.textColor = diFXColor(0.86, 0.86, 0.90, 0.92);
        _darkLabel.font = [UIFont systemFontOfSize:7.5 weight:UIFontWeightMedium];
        _darkLabel.textAlignment = NSTextAlignmentCenter;
        _darkLabel.backgroundColor = [UIColor clearColor];
        _darkLabel.alpha = 0.0;

        [self.layer addSublayer:_shadowLayer];
        [self.layer addSublayer:_track];
        [self addSubview:_lightLabel];
        [self addSubview:_darkLabel];
        [self.layer addSublayer:_knobGroup];
        [_knobGroup addSublayer:_halo];
        [_knobGroup addSublayer:_knob];
        [_knobGroup addSublayer:_sunIcon];
        [_knobGroup addSublayer:_moonIcon];
    }
    return self;
}

- (void)didLayoutSize:(CGSize)size {
    CGFloat w = size.width, h = size.height;
    if (w < 12 || h < 8) return;
    CGRect b = CGRectMake(0, 0, w, h);
    /* 3.2.35: 胶囊轨道铺满 bounds, 避免透出系统 UISwitch 的绿色/灰色底 */
    CGRect trackRect = b;
    _shadowLayer.frame = b;
    _shadowLayer.path = [UIBezierPath bezierPathWithRoundedRect:trackRect cornerRadius:h / 2.0].CGPath;

    _track.frame = trackRect;
    _track.cornerRadius = h / 2.0;
    _track.masksToBounds = YES;

    CGFloat d = h - 3.0;
    if (d > w - 2) d = w - 2;
    CGFloat haloS = d * 1.36;
    _knobGroup.bounds = CGRectMake(0, 0, d, d);
    _halo.frame = CGRectMake(-(haloS - d) / 2.0, -(haloS - d) / 2.0, haloS, haloS);
    _halo.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, haloS, haloS)].CGPath;
    _knob.frame = CGRectMake(0, 0, d, d);
    _knob.cornerRadius = d / 2.0;

    CGFloat c = d / 2.0;
    /* 太阳图标 */
    UIBezierPath *sun = [UIBezierPath bezierPath];
    CGFloat coreR = d * 0.095;
    [sun appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - coreR, c - coreR, coreR * 2, coreR * 2)]];
    CGFloat rayIn = d * 0.155, rayOut = d * 0.225;
    for (int i = 0; i < 8; i++) {
        CGFloat ang = (CGFloat)i * (CGFloat)M_PI / 4.0;
        UIBezierPath *ray = [UIBezierPath bezierPath];
        [ray moveToPoint:CGPointMake(c + cos(ang) * rayIn, c + sin(ang) * rayIn)];
        [ray addLineToPoint:CGPointMake(c + cos(ang) * rayOut, c + sin(ang) * rayOut)];
        [sun appendPath:ray];
    }
    _sunIcon.frame = CGRectMake(0, 0, d, d);
    _sunIcon.path = sun.CGPath;
    _sunIcon.lineWidth = MAX(0.8, d * 0.045);

    /* 月亮图标 */
    UIBezierPath *moon = [UIBezierPath bezierPath];
    CGFloat mr = d * 0.185;
    [moon appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c - mr, c - mr, mr * 2, mr * 2)]];
    CGFloat ox = mr * 0.48, oy = -mr * 0.30;
    [moon appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c + ox - mr * 0.94, c + oy - mr * 0.94, mr * 1.88, mr * 1.88)]];
    moon.usesEvenOddFillRule = YES;
    _moonIcon.frame = CGRectMake(0, 0, d, d);
    _moonIcon.path = moon.CGPath;

    _lightLabel.font = [UIFont systemFontOfSize:MAX(6.5, MIN(8.0, h * 0.25)) weight:UIFontWeightSemibold];
    _darkLabel.font = [UIFont systemFontOfSize:MAX(6.5, MIN(8.0, h * 0.25)) weight:UIFontWeightMedium];

    self.built = YES;
    self.lastSize = size;
    [self applyStateAnimated:NO];
}

- (CGPoint)knobCenterForOn:(BOOL)on {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat d = self.knob.bounds.size.width;
    if (d <= 0) d = h - 3.0;
    CGFloat margin = (h - d) / 2.0;
    CGFloat x = on ? (margin + d / 2.0) : (w - margin - d / 2.0);
    return CGPointMake(x, h / 2.0);
}

- (void)applyStateAnimated:(BOOL)animated {
    if (!self.built) return;
    BOOL on = self.isOn; /* ON = Light(旋钮在左), OFF = Dark(旋钮在右) */
    CFTimeInterval dur = animated ? 0.30 : 0;

    NSArray *lightTrackCols = @[(id)diFXColor(0.985, 0.985, 0.99, 1).CGColor, (id)diFXColor(0.86, 0.86, 0.90, 1).CGColor];
    NSArray *darkTrackCols = @[(id)diFXColor(0.20, 0.20, 0.23, 1).CGColor, (id)diFXColor(0.10, 0.10, 0.12, 1).CGColor];
    id oldCols = self.track.colors;
    NSArray *newCols = on ? lightTrackCols : darkTrackCols;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.track.colors = newCols;
    self.track.borderColor = (on ? diFXColor(1, 1, 1, 0.65) : diFXColor(1, 1, 1, 0.14)).CGColor;
    self.track.borderWidth = 0.8;
    [CATransaction commit];
    if (dur > 0.001 && oldCols) {
        CABasicAnimation *ca = [CABasicAnimation animationWithKeyPath:@"colors"];
        ca.fromValue = oldCols;
        ca.toValue = newCols;
        ca.duration = dur;
        ca.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.track addAnimation:ca forKey:@"trackColors"];
    }

    NSArray *lightKnobCols = @[(id)diFXColor(1, 1, 1, 0.80).CGColor, (id)diFXColor(0.92, 0.92, 0.96, 0.34).CGColor];
    NSArray *darkKnobCols = @[(id)diFXColor(0.24, 0.24, 0.27, 0.92).CGColor, (id)diFXColor(0.11, 0.11, 0.13, 0.96).CGColor];
    id oldKCols = self.knob.colors;
    NSArray *newKCols = on ? lightKnobCols : darkKnobCols;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.knob.colors = newKCols;
    self.knob.borderColor = (on ? diFXColor(1, 1, 1, 0.72) : diFXColor(1, 1, 1, 0.16)).CGColor;
    self.knob.shadowColor = on ? [UIColor blackColor].CGColor : diFXColor(1, 1, 1, 0.35).CGColor;
    self.knob.shadowOpacity = on ? 0.25f : 0.45f;
    [CATransaction commit];
    if (dur > 0.001 && oldKCols) {
        CABasicAnimation *ca = [CABasicAnimation animationWithKeyPath:@"colors"];
        ca.fromValue = oldKCols;
        ca.toValue = newKCols;
        ca.duration = dur;
        ca.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.knob addAnimation:ca forKey:@"knobColors"];
    }

    diFXAnimateOpacity(self.sunIcon, self.sunIcon.opacity, on ? 1.0 : 0.0, dur);
    diFXAnimateOpacity(self.moonIcon, self.moonIcon.opacity, on ? 0.0 : 1.0, dur);
    if (dur > 0.001) {
        [UIView animateWithDuration:dur animations:^{
            self.lightLabel.alpha = on ? 1.0 : 0.0;
            self.darkLabel.alpha = on ? 0.0 : 1.0;
        }];
    } else {
        self.lightLabel.alpha = on ? 1.0 : 0.0;
        self.darkLabel.alpha = on ? 0.0 : 1.0;
    }

    /* 文字位置: Light 在旋钮右侧, Dark 在旋钮左侧 */
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat d = self.knob.bounds.size.width;
    CGFloat labelH = h * 0.55;
    CGFloat margin = (h - d) / 2.0;
    CGFloat knobCX = on ? (margin + d / 2.0) : (w - margin - d / 2.0);
    if (on) {
        CGFloat left = margin + d * 0.94;
        _lightLabel.frame = CGRectMake(left, (h - labelH) / 2.0, MAX(4.0, w - left - 1.5), labelH);
        _darkLabel.frame = CGRectMake(1.0, (h - labelH) / 2.0, MAX(4.0, w - 1.0 - d * 0.94), labelH);
    } else {
        CGFloat right = w - margin - d * 0.94;
        _darkLabel.frame = CGRectMake(1.5, (h - labelH) / 2.0, MAX(4.0, right - 1.5), labelH);
        _lightLabel.frame = CGRectMake(diFXLeftPt(d, w), (h - labelH) / 2.0, MAX(4.0, w - diFXLeftPt(d, w) - 1.5), labelH);
    }
    (void)knobCX;

    CGPoint target = [self knobCenterForOn:on];
    CGPoint from = self.knobGroup.position;
    if (CGPointEqualToPoint(from, CGPointZero)) from = target;
    if (animated && !CGPointEqualToPoint(from, target)) {
        CASpringAnimation *sp = [CASpringAnimation animationWithKeyPath:@"position"];
        sp.fromValue = [NSValue valueWithCGPoint:from];
        sp.toValue = [NSValue valueWithCGPoint:target];
        sp.duration = 0.40;
        sp.damping = 15.0;
        sp.stiffness = 200.0;
        sp.mass = 1.0;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        self.knobGroup.position = target;
        [CATransaction commit];
        [self.knobGroup addAnimation:sp forKey:@"knobMove"];

        /* 旋钮轻微回弹缩放 */
        CAKeyframeAnimation *kf = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        kf.values = @[@1.0, @0.92, @1.05, @1.0];
        kf.duration = 0.38;
        kf.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.knobGroup addAnimation:kf forKey:@"knobSquash"];
    } else {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        self.knobGroup.position = target;
        [CATransaction commit];
    }
}

- (void)syncOn:(BOOL)on animated:(BOOL)animated {
    BOOL changed = (on != self.isOn);
    [super syncOn:on animated:animated];
    if (!self.built) return;
    [self applyStateAnimated:(animated && changed)];
}
@end

/* ============================ 管理器 ============================ */
static char kDIFXOverlayKey;
static char kDIFXAttachingKey;
static char kDIFXTargetKey;

static BOOL diFXIsSaoqiangView(UIView *v) {
    if (!v) return NO;
    NSString *cn = NSStringFromClass([v class]);
    return [cn rangeOfString:@"Saoqiang"].location != NSNotFound;
}

static char kDIFXHidByUsKey;

static void diFXHideSaoqiangView(UIView *v, BOOL hide) {
    if (!v) return;
    if (hide) {
        if (!v.hidden) {
            v.hidden = YES;
            objc_setAssociatedObject(v, &kDIFXHidByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (objc_getAssociatedObject(v, &kDIFXHidByUsKey)) {
        objc_setAssociatedObject(v, &kDIFXHidByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        v.hidden = NO;
    }
}

static void diFXShowSaoqiangAround(UISwitch *sw, BOOL show) {
    @try {
        for (UIView *sub in [sw.subviews copy]) {
            if (diFXIsSaoqiangView(sub)) diFXHideSaoqiangView(sub, !show);
        }
        UIView *p = sw.superview;
        if (p) {
            for (UIView *sib in [p.subviews copy]) {
                if (sib == sw) continue;
                if (diFXIsSaoqiangView(sib) && CGRectIntersectsRect(sib.frame, sw.frame)) {
                    diFXHideSaoqiangView(sib, !show);
                }
            }
        }
    } @catch (NSException *e) { }
}

@interface DIFXManager : NSObject
+ (instancetype)shared;
- (void)attachToSwitch:(UISwitch *)sw;
- (void)syncSwitch:(UISwitch *)sw animated:(BOOL)animated;
- (void)enforceOverlayOnSwitch:(UISwitch *)sw;
@end

@implementation DIFXManager
+ (instancetype)shared {
    static DIFXManager *m = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [[DIFXManager alloc] init]; });
    return m;
}

- (void)enforceOverlayOnSwitch:(UISwitch *)sw {
    if (![sw isKindOfClass:[UISwitch class]]) return;
    DIFXBaseView *ov = objc_getAssociatedObject(sw, &kDIFXOverlayKey);
    if (!ov) return;
    if (diFXReadStyle() == 0) return;
    @try {
        if (ov.superview != sw) [sw addSubview:ov];
        if (!CGRectEqualToRect(ov.frame, sw.bounds)) ov.frame = sw.bounds;
        /* 3.2.35: 原版骚强 dylib 也会往 UISwitch 里塞 SaoqiangSwitchArtView,
           且它的 hook 若排在我们之后会把它的视图置于顶层。这里只隐藏骚强视图
           (不动系统内部 _UISwitchInternalView, 保证触摸/拖动仍然有效), 再把
           我们的浮层提到最顶层。 */
        for (UIView *sub in [sw.subviews copy]) {
            if (sub == ov) continue;
            if (diFXIsSaoqiangView(sub)) diFXHideSaoqiangView(sub, YES);
        }
        UIView *p = sw.superview;
        if (p) {
            for (UIView *sib in [p.subviews copy]) {
                if (sib == sw) continue;
                if (diFXIsSaoqiangView(sib) && CGRectIntersectsRect(sib.frame, sw.frame)) {
                    diFXHideSaoqiangView(sib, YES);
                }
            }
        }
        if ([sw.subviews lastObject] != ov) [sw bringSubviewToFront:ov];
    } @catch (NSException *e) { }
}

- (void)attachToSwitch:(UISwitch *)sw {
    if (![sw isKindOfClass:[UISwitch class]]) return;
    if (objc_getAssociatedObject(sw, &kDIFXAttachingKey)) return;
    objc_setAssociatedObject(sw, &kDIFXAttachingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSInteger style = diFXReadStyle();
    DIFXBaseView *ov = objc_getAssociatedObject(sw, &kDIFXOverlayKey);
    if (style == 0) {
        if (ov) {
            @try { [ov removeFromSuperview]; } @catch (NSException *e) { }
            objc_setAssociatedObject(sw, &kDIFXOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            /* 仅在确实移除过我们的浮层时才复位原版视图, 并异步请求重排,
               避免 style=0 时在 layoutSubviews 里反复 setNeedsLayout 造成自激循环 */
            diFXShowSaoqiangAround(sw, YES);
            __weak UISwitch *wsw = sw;
            dispatch_async(dispatch_get_main_queue(), ^{
                UISwitch *s = wsw;
                if (s) { @try { [s setNeedsLayout]; } @catch (NSException *e) { } }
            });
        }
        objc_setAssociatedObject(sw, &kDIFXAttachingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CGRect b = sw.bounds;
    if (b.size.width < 20 || b.size.height < 14) {
        objc_setAssociatedObject(sw, &kDIFXAttachingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (ov && ov.styleId != style) {
        @try { [ov removeFromSuperview]; } @catch (NSException *e) { }
        objc_setAssociatedObject(sw, &kDIFXOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ov = nil;
    }
    @try {
        sw.clipsToBounds = NO;
        sw.layer.masksToBounds = NO;
    } @catch (NSException *e) { }

    /* 监听 valueChanged 兜底, 某些系统路径不会走 setOn:animated: */
    if (!objc_getAssociatedObject(sw, &kDIFXTargetKey)) {
        objc_setAssociatedObject(sw, &kDIFXTargetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        @try {
            [sw addTarget:self action:@selector(swValueChanged:) forControlEvents:UIControlEventValueChanged];
        } @catch (NSException *e) { }
    }

    if (!ov) {
        if (style == 1) ov = [[DIFXDayNightView alloc] initWithFrame:b];
        else ov = [[DIFXGlassView alloc] initWithFrame:b];
        ov.styleId = style;
        objc_setAssociatedObject(sw, &kDIFXOverlayKey, ov, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sw addSubview:ov];
        static NSInteger sAttachLogCount = 0;
        if (sAttachLogCount < 24) {
            sAttachLogCount++;
            diFXLog(@"attach style=%ld switch=%@ bounds=%@ subviews=%lu",
                    (long)style, NSStringFromClass([sw class]),
                    NSStringFromCGRect(b), (unsigned long)sw.subviews.count);
        }
    } else if (!CGRectEqualToRect(ov.frame, b)) {
        ov.frame = b;
    }
    [self enforceOverlayOnSwitch:sw];
    [ov syncOn:sw.on animated:NO];
    objc_setAssociatedObject(sw, &kDIFXAttachingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    /* 原版骚强 hook 若在我们的 hook 之后运行, 会把它的视图重新放上来/显示;
       延后到本轮 runloop 结束再强制一次顶层顺序。 */
    __weak UISwitch *weakSw = sw;
    dispatch_async(dispatch_get_main_queue(), ^{
        UISwitch *s = weakSw;
        if (s) [[DIFXManager shared] enforceOverlayOnSwitch:s];
    });
}

- (void)swValueChanged:(UISwitch *)sw {
    @try { [self syncSwitch:sw animated:YES]; } @catch (NSException *e) { }
}

- (void)syncSwitch:(UISwitch *)sw animated:(BOOL)animated {
    if (![sw isKindOfClass:[UISwitch class]]) return;
    NSInteger style = diFXReadStyle();
    DIFXBaseView *ov = objc_getAssociatedObject(sw, &kDIFXOverlayKey);
    if (style == 0) {
        if (ov) [self attachToSwitch:sw]; /* 清理并恢复原版 */
        return;
    }
    if (!ov || ov.styleId != style) {
        [self attachToSwitch:sw];
        return;
    }
    [self enforceOverlayOnSwitch:sw];
    [ov syncOn:sw.on animated:animated];
    __weak UISwitch *weakSw = sw;
    dispatch_async(dispatch_get_main_queue(), ^{
        UISwitch *s = weakSw;
        if (s) [[DIFXManager shared] enforceOverlayOnSwitch:s];
    });
}
@end

/* ==================== 设置页自定义预览浮层 ====================
   原版设置页的 LIVE PREVIEW 是 SaoqiangSwitchArtPrefsPreview (自绘, 不是 UISwitch),
   所以选新样式后预览不会变。这里导出 C 函数给漂流岛设置页 bundle 通过 dlsym 调用,
   在预览区域盖上一层我们的 DIFX 视图, 点击可来回切换动画。 */
@interface DIFXPreviewHost : UIView
@property (nonatomic, strong) DIFXBaseView *fx;
@property (nonatomic, assign) NSInteger styleId;
@end

@implementation DIFXPreviewHost
- (instancetype)initWithFrame:(CGRect)frame style:(NSInteger)style {
    self = [super initWithFrame:frame];
    if (self) {
        _styleId = style;
        self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.clipsToBounds = NO;
        if (style == 1) _fx = [[DIFXDayNightView alloc] initWithFrame:self.bounds];
        else _fx = [[DIFXGlassView alloc] initWithFrame:self.bounds];
        _fx.styleId = style;
        _fx.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_fx];
        [_fx syncOn:YES animated:NO];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap)];
        [self addGestureRecognizer:tap];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGRectEqualToRect(self.fx.frame, self.bounds)) self.fx.frame = self.bounds;
    [self.fx syncOn:self.fx.isOn animated:NO];
}
- (void)onTap {
    [self.fx syncOn:!self.fx.isOn animated:YES];
}
@end

__attribute__((visibility("default")))
void diFXAttachToPreview(UIView *host, NSInteger style) {
    if (![NSThread isMainThread]) {
        __weak UIView *weakHost = host;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *h = weakHost;
            if (h) diFXAttachToPreview(h, style);
        });
        return;
    }
    @try {
        if (!host || ![host isKindOfClass:[UIView class]]) return;
        static char kPreviewHostKey;
        DIFXPreviewHost *ph = objc_getAssociatedObject(host, &kPreviewHostKey);
        if (style != 1 && style != 2) {
            if (ph) {
                [ph removeFromSuperview];
                objc_setAssociatedObject(host, &kPreviewHostKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [host setNeedsLayout];
            }
            return;
        }
        if (ph && ph.styleId != style) {
            [ph removeFromSuperview];
            objc_setAssociatedObject(host, &kPreviewHostKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ph = nil;
        }
        CGRect b = host.bounds;
        if (b.size.width < 12 || b.size.height < 8) return;
        if (!ph) {
            ph = [[DIFXPreviewHost alloc] initWithFrame:b style:style];
            objc_setAssociatedObject(host, &kPreviewHostKey, ph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [host addSubview:ph];
            diFXLog(@"preview attach style=%ld host=%@ bounds=%@", (long)style, NSStringFromClass([host class]), NSStringFromCGRect(b));
        } else if (!CGRectEqualToRect(ph.frame, b)) {
            ph.frame = b;
        }
        [host bringSubviewToFront:ph];
    } @catch (NSException *e) {
        diFXLog(@"preview attach exception: %@", e.reason);
    }
}

/* ============================ UISwitch Hook ============================ */
static IMP gDIFXOrigLayout = NULL;
static IMP gDIFXOrigSetOn = NULL;

static void diFXLayoutHooked(id self, SEL _cmd) {
    if (gDIFXOrigLayout) ((void (*)(id, SEL))gDIFXOrigLayout)(self, _cmd);
    @try {
        if ([self isKindOfClass:[UISwitch class]])
            [[DIFXManager shared] attachToSwitch:(UISwitch *)self];
    } @catch (NSException *e) { }
}

static void diFXSetOnHooked(id self, SEL _cmd, BOOL on, BOOL animated) {
    if (gDIFXOrigSetOn) ((void (*)(id, SEL, BOOL, BOOL))gDIFXOrigSetOn)(self, _cmd, on, animated);
    @try {
        if ([self isKindOfClass:[UISwitch class]])
            [[DIFXManager shared] syncSwitch:(UISwitch *)self animated:animated];
    } @catch (NSException *e) { }
}

static void diFXWalkView(UIView *v) {
    if (!v) return;
    if ([v isKindOfClass:[UISwitch class]]) {
        [[DIFXManager shared] attachToSwitch:(UISwitch *)v];
    }
    NSArray<UIView *> *subs = [v.subviews copy];
    for (UIView *s in subs) diFXWalkView(s);
}

static void diFXRefreshAll(void) {
    @try {
        if (![NSThread isMainThread]) {
            dispatch_async(dispatch_get_main_queue(), ^{ diFXRefreshAll(); });
            return;
        }
        UIApplication *app = [UIApplication sharedApplication];
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) diFXWalkView(w);
        }
    } @catch (NSException *e) { }
}

__attribute__((constructor)) static void diFXInit(void) {
    Class cls = objc_getClass("UISwitch");
    if (cls) {
        MSHookMessageEx(cls, @selector(layoutSubviews), (IMP)diFXLayoutHooked, &gDIFXOrigLayout);
        MSHookMessageEx(cls, @selector(setOn:animated:), (IMP)diFXSetOnHooked, &gDIFXOrigSetOn);
    }
    diFXLog(@"loaded pid=%d cls=%d style=%ld", getpid(), cls ? 1 : 0, (long)diFXReadStyle());
    int token = 0;
    notify_register_dispatch(kDIStyleNotify.UTF8String, &token, dispatch_get_main_queue(), ^(int t) {
        (void)t;
        diFXResetStyleCache();
        diFXLog(@"notify style=%ld", (long)diFXReadStyle());
        diFXRefreshAll();
    });
}
