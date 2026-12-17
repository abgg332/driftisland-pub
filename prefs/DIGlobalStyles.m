#import "DIGlobalStyles.h"
#import <math.h>

static UIColor *digsColor(uint32_t rgb, CGFloat a) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0
                           alpha:a];
}

static void digsPulse(CALayer *layer, NSString *key, CGFloat minScale, CGFloat maxScale,
                      CFTimeInterval duration, NSString *path) {
    if (!layer) return;
    CABasicAnimation *p = [CABasicAnimation animationWithKeyPath:path ?: @"transform.scale"];
    p.fromValue = @(minScale);
    p.toValue = @(maxScale);
    p.autoreverses = YES;
    p.duration = duration;
    p.repeatCount = HUGE_VALF;
    p.removedOnCompletion = NO;
    p.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:p forKey:key];
}

static CAGradientLayer *digsLinearGradient(CGRect frame, NSArray *colors, CGPoint start, CGPoint end) {
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = frame;
    g.colors = colors;
    g.startPoint = start;
    g.endPoint = end;
    return g;
}

static CAGradientLayer *digsRadialGradient(CGRect frame, NSArray *colors, NSArray *locations,
                                           CGPoint start, CGPoint end) {
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = frame;
    g.type = kCAGradientLayerRadial;
    g.colors = colors;
    if (locations) g.locations = locations;
    g.startPoint = start;
    g.endPoint = end;
    return g;
}

#pragma mark - 渲染器基类

@interface DIGSStyleRenderer ()
@property (nonatomic, strong, readwrite) CALayer *root;
@property (nonatomic, strong) CALayer *onTrack;
@property (nonatomic, strong) CALayer *offTrack;
@property (nonatomic, strong) CALayer *thumb;
@property (nonatomic, assign) CGSize boundsSize;
@property (nonatomic, assign) CGSize artSize;
@property (nonatomic, assign) CGPoint artOrigin;
@property (nonatomic, assign) CGFloat inset;
@property (nonatomic, assign) CGFloat thumbD;
@property (nonatomic, assign) CGFloat travel;
@property (nonatomic, assign, readwrite) NSInteger theme;
@property (nonatomic, assign, readwrite) BOOL isOn;
@property (nonatomic, assign) CGFloat progress;
@property (nonatomic, assign) BOOL laidOut;
- (void)buildArt;
- (void)layoutArt;
- (void)applyThumbProgress:(CGFloat)progress;
- (void)updateStateAppearance:(BOOL)on;
- (CGPoint)thumbCenterForProgress:(CGFloat)progress;
@end

/* 开关本体保持视频里的胶囊比例（约 1.66:1）。设置页预览区域是个扁长条，
   所以这里做一次等比居中，避免图形被横向拉扁。 */
static const CGFloat kDIGSSwitchAspect = 1.66;

@implementation DIGSStyleRenderer

- (instancetype)initWithTheme:(NSInteger)theme {
    self = [super init];
    if (!self) return nil;
    _theme = theme;
    _isOn = YES;
    _progress = 1.0;
    _root = [CALayer layer];
    _root.masksToBounds = NO;
    _root.backgroundColor = [UIColor clearColor].CGColor;
    _offTrack = [CALayer layer];
    _offTrack.masksToBounds = YES;
    _offTrack.backgroundColor = [UIColor clearColor].CGColor;
    _offTrack.opacity = 0.0f;
    _onTrack = [CALayer layer];
    _onTrack.masksToBounds = YES;
    _onTrack.backgroundColor = [UIColor clearColor].CGColor;
    _onTrack.opacity = 1.0f;
    _thumb = [CALayer layer];
    _thumb.masksToBounds = NO;
    _thumb.backgroundColor = [UIColor clearColor].CGColor;
    [_root addSublayer:_offTrack];
    [_root addSublayer:_onTrack];
    [_root addSublayer:_thumb];
    [self buildArt];
    return self;
}

- (void)buildArt { }

- (void)layoutArt { }

- (void)applyThumbProgress:(CGFloat)progress { (void)progress; }

- (void)updateStateAppearance:(BOOL)on { (void)on; }

- (void)layoutWithSize:(CGSize)size {
    if (size.width < 4.0 || size.height < 4.0) return;
    self.boundsSize = size;
    CGFloat ah = size.height;
    CGFloat aw = MIN(size.width, ah * kDIGSSwitchAspect);
    self.artSize = CGSizeMake(aw, ah);
    self.artOrigin = CGPointMake((size.width - aw) * 0.5, 0.0);
    self.inset = MAX(1.0, ah * 0.055);
    self.thumbD = MAX(4.0, ah - self.inset * 2.0);
    self.travel = MAX(0.0, aw - self.thumbD - self.inset * 2.0);
    self.root.bounds = CGRectMake(0.0, 0.0, size.width, size.height);
    CGRect art = CGRectMake(self.artOrigin.x, self.artOrigin.y, aw, ah);
    self.onTrack.frame = art;
    self.offTrack.frame = art;
    self.onTrack.cornerRadius = ah * 0.5;
    self.offTrack.cornerRadius = ah * 0.5;
    [self layoutArt];
    self.laidOut = YES;
    [self updateStateAppearance:self.isOn];
    [self syncVisual];
}

- (CGPoint)thumbCenterForProgress:(CGFloat)progress {
    CGFloat p = MAX(0.0, MIN(1.0, progress));
    return CGPointMake(self.artOrigin.x + self.inset + self.thumbD * 0.5 + self.travel * p,
                       self.artOrigin.y + self.artSize.height * 0.5);
}

- (void)syncVisual {
    if (!self.laidOut) return;
    CGFloat p = MAX(0.0, MIN(1.0, self.progress));
    CGPoint c = [self thumbCenterForProgress:p];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.onTrack.opacity = (float)p;
    self.offTrack.opacity = (float)(1.0 - p);
    self.thumb.bounds = CGRectMake(0.0, 0.0, self.thumbD, self.thumbD);
    self.thumb.position = c;
    [self applyThumbProgress:p];
    [CATransaction commit];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    BOOL changed = (_isOn != on);
    _isOn = on;
    if (!self.laidOut) return;
    CGFloat target = on ? 1.0 : 0.0;
    CGFloat oldP = self.progress;
    if (animated && fabs(oldP - target) > 0.001) {
        CGPoint oldC = [self thumbCenterForProgress:oldP];
        CGPoint newC = [self thumbCenterForProgress:target];
        float oldOn = (float)oldP;
        float oldOff = (float)(1.0 - oldP);
        _progress = target;
        [self updateStateAppearance:on];
        [self syncVisual];
        CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"position"];
        spring.fromValue = [NSValue valueWithCGPoint:oldC];
        spring.toValue = [NSValue valueWithCGPoint:newC];
        spring.mass = 1.0;
        spring.stiffness = 260.0;
        spring.damping = 22.0;
        spring.initialVelocity = 0.0;
        spring.duration = 0.36;
        [self.thumb addAnimation:spring forKey:@"digs_move"];
        CABasicAnimation *onFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        onFade.fromValue = @(oldOn);
        onFade.toValue = @((float)target);
        onFade.duration = 0.28;
        onFade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.onTrack addAnimation:onFade forKey:@"digs_onfade"];
        CABasicAnimation *offFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        offFade.fromValue = @(oldOff);
        offFade.toValue = @((float)(1.0 - target));
        offFade.duration = 0.28;
        offFade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.offTrack addAnimation:offFade forKey:@"digs_offfade"];
    } else if (changed || fabs(oldP - target) > 0.001) {
        _progress = target;
        [self updateStateAppearance:on];
        [self syncVisual];
    }
}

- (void)setInteractiveProgress:(CGFloat)progress {
    if (!self.laidOut) return;
    CGFloat p = MAX(0.0, MIN(1.0, progress));
    BOOL on = (p >= 0.5);
    if (on != _isOn) {
        _isOn = on;
        [self updateStateAppearance:on];
    }
    _progress = p;
    [self syncVisual];
}

- (void)remove {
    @try { [self.root removeFromSuperlayer]; } @catch (NSException *e) { }
    [self stopAnimationsInLayer:self.root];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)stopAnimationsInLayer:(CALayer *)layer {
    for (CALayer *l in layer.sublayers) {
        [l removeAllAnimations];
        [self stopAnimationsInLayer:l];
    }
    [layer removeAllAnimations];
}
@end

#pragma mark - 款式一：黑胶唱针 —— 橙黄胶囊 + 左侧金色音柱 + 右侧旋转黑胶唱片

@interface DIGSVinylRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *onSheen;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) NSArray<CALayer *> *bars;
@property (nonatomic, strong) CALayer *disc;
@property (nonatomic, strong) CAShapeLayer *discRings;
@property (nonatomic, strong) CAShapeLayer *discSheen;
@property (nonatomic, strong) CAShapeLayer *discLabel;
@property (nonatomic, strong) CAShapeLayer *discCore;
@end

@implementation DIGSVinylRenderer

- (void)buildArt {
    // 开启态：亮黄→金橙 胶囊底
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFD866,1).CGColor,
          (__bridge id)digsColor(0xF9C455,1).CGColor,
          (__bridge id)digsColor(0xEFAE35,1).CGColor],
        CGPointMake(0.2, 0.0), CGPointMake(0.8, 1.0));
    [self.onTrack addSublayer:self.onBg];

    self.onSheen = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFFFFF,0.28).CGColor,
          (__bridge id)digsColor(0xFFFFFF,0.0).CGColor],
        CGPointMake(0.0, 0.0), CGPointMake(0.0, 1.0));
    [self.onTrack addSublayer:self.onSheen];

    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xB4B8BE,1).CGColor,
          (__bridge id)digsColor(0x878C92,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.offTrack addSublayer:self.offBg];

    // 左侧三根音柱
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:3];
    for (NSInteger i = 0; i < 3; i++) {
        CALayer *bar = [CALayer layer];
        bar.backgroundColor = digsColor(0x8A5F1C, 1).CGColor;
        [self.onTrack addSublayer:bar];
        [arr addObject:bar];
    }
    self.bars = arr;

    // 黑胶唱片
    self.disc = [CALayer layer];
    self.disc.backgroundColor = digsColor(0x1E1729, 1).CGColor;
    self.disc.masksToBounds = YES;
    [self.thumb addSublayer:self.disc];

    self.discRings = [CAShapeLayer layer];
    self.discRings.fillColor = [UIColor clearColor].CGColor;
    self.discRings.strokeColor = digsColor(0x362D48, 1).CGColor;
    [self.disc addSublayer:self.discRings];

    self.discSheen = [CAShapeLayer layer];
    self.discSheen.fillColor = [UIColor clearColor].CGColor;
    self.discSheen.strokeColor = digsColor(0xFFFFFF, 0.20).CGColor;
    self.discSheen.lineCap = kCALineCapRound;
    [self.disc addSublayer:self.discSheen];

    self.discLabel = [CAShapeLayer layer];
    self.discLabel.fillColor = digsColor(0xFF6947, 1).CGColor;
    [self.disc addSublayer:self.discLabel];

    self.discCore = [CAShapeLayer layer];
    self.discCore.fillColor = digsColor(0xFF9B82, 1).CGColor;
    [self.disc addSublayer:self.discCore];
}

- (void)layoutArt {
    CGSize s = self.artSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.onSheen.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    // 音柱：中柱最高，左右较矮，底部对齐
    CGFloat bw = h * 0.115;
    CGFloat gap = h * 0.080;
    CGFloat baseY = h * 0.785;
    CGFloat heights[3] = { h * 0.33, h * 0.48, h * 0.37 };
    CGFloat cx0 = w * 0.215;
    for (NSInteger i = 0; i < 3; i++) {
        CALayer *bar = self.bars[(NSUInteger)i];
        bar.bounds = CGRectMake(0.0, 0.0, bw, heights[i]);
        bar.anchorPoint = CGPointMake(0.5, 1.0);
        bar.position = CGPointMake(cx0 + (bw + gap) * (CGFloat)i, baseY);
        bar.cornerRadius = bw * 0.36;
        [bar removeAnimationForKey:@"vinyl_bar"];
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
        a.fromValue = @(0.28);
        a.toValue = @(1.0);
        a.duration = 0.55 + 0.12 * (CGFloat)i;
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.removedOnCompletion = NO;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        a.timeOffset = 0.17 * (CGFloat)i;
        [bar addAnimation:a forKey:@"vinyl_bar"];
    }

    // 唱片：占据滑块位置，直径接近胶囊高度
    CGFloat d = self.thumbD;
    CGFloat dd = d * 0.90;
    self.disc.frame = CGRectMake((d - dd) * 0.5, (d - dd) * 0.5, dd, dd);
    self.disc.cornerRadius = dd * 0.5;
    [self layoutDiscWithDiameter:dd];

    [self.disc removeAnimationForKey:@"vinyl_spin"];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0.0;
    spin.toValue = @(M_PI * 2.0);
    spin.duration = 2.6;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [self.disc addAnimation:spin forKey:@"vinyl_spin"];
}

- (void)layoutDiscWithDiameter:(CGFloat)dd {
    CGRect b = CGRectMake(0.0, 0.0, dd, dd);
    CGFloat c = dd * 0.5;

    UIBezierPath *rp = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat r = dd * (0.245 + 0.072 * (CGFloat)i);
        [rp moveToPoint:CGPointMake(c + r, c)];
        [rp addArcWithCenter:CGPointMake(c, c) radius:r startAngle:0 endAngle:M_PI * 2.0 clockwise:YES];
    }
    self.discRings.frame = b;
    self.discRings.path = rp.CGPath;
    self.discRings.lineWidth = dd * 0.022;

    UIBezierPath *sp = [UIBezierPath bezierPath];
    [sp addArcWithCenter:CGPointMake(c, c) radius:dd * 0.40
              startAngle:-2.35 endAngle:-1.25 clockwise:YES];
    self.discSheen.frame = b;
    self.discSheen.path = sp.CGPath;
    self.discSheen.lineWidth = dd * 0.05;

    CGFloat lr = dd * 0.215;
    self.discLabel.frame = b;
    self.discLabel.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(c - lr, c - lr, lr * 2.0, lr * 2.0)].CGPath;

    CGFloat cr = dd * 0.075;
    self.discCore.frame = b;
    self.discCore.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(c - cr, c - cr, cr * 2.0, cr * 2.0)].CGPath;
}

- (void)applyThumbProgress:(CGFloat)progress { (void)progress; }

- (void)updateStateAppearance:(BOOL)on { (void)on; }
@end

#pragma mark - 款式二：离子涡轮 —— 深青黑底 + 左侧青绿喷口 + 右侧十叶转子与能量灯

@interface DIGSIonRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) CAShapeLayer *jet;
@property (nonatomic, strong) CAShapeLayer *jetCore;
@property (nonatomic, strong) CAShapeLayer *outerRing;
@property (nonatomic, strong) CAShapeLayer *blades;
@property (nonatomic, strong) CAShapeLayer *innerDisc;
@property (nonatomic, strong) CAShapeLayer *lampHalo;
@property (nonatomic, strong) CAShapeLayer *lamp;
@end

@implementation DIGSIonRenderer

- (void)buildArt {
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x182624,1).CGColor,
          (__bridge id)digsColor(0x0D1514,1).CGColor],
        CGPointMake(0.0, 0.0), CGPointMake(1.0, 1.0));
    [self.onTrack addSublayer:self.onBg];

    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xB4B8BE,1).CGColor,
          (__bridge id)digsColor(0x878C92,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.offTrack addSublayer:self.offBg];

    // 左侧青绿喷口（楔形）
    self.jet = [CAShapeLayer layer];
    self.jet.fillColor = digsColor(0x2C9B9E, 1).CGColor;
    [self.onTrack addSublayer:self.jet];

    self.jetCore = [CAShapeLayer layer];
    self.jetCore.fillColor = digsColor(0x49C8C0, 0.85).CGColor;
    [self.onTrack addSublayer:self.jetCore];

    // 右侧涡轮
    self.outerRing = [CAShapeLayer layer];
    self.outerRing.fillColor = [UIColor clearColor].CGColor;
    self.outerRing.strokeColor = digsColor(0xA8CBCF, 1).CGColor;
    [self.thumb addSublayer:self.outerRing];

    self.blades = [CAShapeLayer layer];
    self.blades.fillColor = [UIColor clearColor].CGColor;
    self.blades.strokeColor = digsColor(0x5C8791, 1).CGColor;
    self.blades.lineCap = kCALineCapRound;
    [self.thumb addSublayer:self.blades];

    self.innerDisc = [CAShapeLayer layer];
    self.innerDisc.fillColor = digsColor(0x15272D, 1).CGColor;
    [self.thumb addSublayer:self.innerDisc];

    self.lampHalo = [CAShapeLayer layer];
    self.lampHalo.fillColor = digsColor(0x2A8E92, 0.55).CGColor;
    [self.thumb addSublayer:self.lampHalo];

    self.lamp = [CAShapeLayer layer];
    self.lamp.fillColor = digsColor(0xBEFFFF, 1).CGColor;
    self.lamp.shadowColor = digsColor(0x7BFFF4, 1).CGColor;
    self.lamp.shadowOpacity = 1.0f;
    self.lamp.shadowOffset = CGSizeMake(0.0, 0.0);
    [self.thumb addSublayer:self.lamp];
}

- (void)layoutArt {
    CGSize s = self.artSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    // 左侧楔形喷口：左窄右宽
    CGFloat cy = h * 0.5;
    CGFloat x0 = w * 0.165, x1 = w * 0.335;
    UIBezierPath *jp = [UIBezierPath bezierPath];
    [jp moveToPoint:CGPointMake(x0, cy - h * 0.095)];
    [jp addLineToPoint:CGPointMake(x1, cy - h * 0.185)];
    [jp addLineToPoint:CGPointMake(x1, cy + h * 0.185)];
    [jp addLineToPoint:CGPointMake(x0, cy + h * 0.095)];
    [jp closePath];
    self.jet.frame = self.onTrack.bounds;
    self.jet.path = jp.CGPath;

    UIBezierPath *jc = [UIBezierPath bezierPath];
    [jc moveToPoint:CGPointMake(x0 + (x1 - x0) * 0.18, cy - h * 0.050)];
    [jc addLineToPoint:CGPointMake(x1 - (x1 - x0) * 0.14, cy - h * 0.105)];
    [jc addLineToPoint:CGPointMake(x1 - (x1 - x0) * 0.14, cy + h * 0.105)];
    [jc addLineToPoint:CGPointMake(x0 + (x1 - x0) * 0.18, cy + h * 0.050)];
    [jc closePath];
    self.jetCore.frame = self.onTrack.bounds;
    self.jetCore.path = jc.CGPath;

    CGFloat d = self.thumbD;
    CGFloat c = d * 0.5;

    self.outerRing.frame = CGRectMake(0.0, 0.0, d, d);
    CGFloat orInset = d * 0.045;
    self.outerRing.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(orInset, orInset, d - orInset * 2.0, d - orInset * 2.0)].CGPath;
    self.outerRing.lineWidth = d * 0.075;

    // 十叶转子
    UIBezierPath *bp = [UIBezierPath bezierPath];
    NSInteger bladeCount = 10;
    CGFloat r0 = d * 0.250, r1 = d * 0.388;
    for (NSInteger i = 0; i < bladeCount; i++) {
        CGFloat a = (CGFloat)i / (CGFloat)bladeCount * M_PI * 2.0;
        CGFloat dx = cos(a), dy = sin(a);
        [bp moveToPoint:CGPointMake(c + dx * r0, c + dy * r0)];
        [bp addLineToPoint:CGPointMake(c + dx * r1, c + dy * r1)];
    }
    self.blades.frame = CGRectMake(0.0, 0.0, d, d);
    self.blades.path = bp.CGPath;
    self.blades.lineWidth = d * 0.100;

    CGFloat ir = d * 0.245;
    self.innerDisc.frame = CGRectMake(0.0, 0.0, d, d);
    self.innerDisc.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(c - ir, c - ir, ir * 2.0, ir * 2.0)].CGPath;

    CGFloat hr = d * 0.165;
    self.lampHalo.frame = CGRectMake(0.0, 0.0, d, d);
    self.lampHalo.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(c - hr, c - hr, hr * 2.0, hr * 2.0)].CGPath;

    CGFloat lr = d * 0.086;
    self.lamp.frame = CGRectMake(0.0, 0.0, d, d);
    self.lamp.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(c - lr, c - lr, lr * 2.0, lr * 2.0)].CGPath;
    self.lamp.shadowRadius = d * 0.075;

    [self.blades removeAnimationForKey:@"ion_spin"];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0.0;
    spin.toValue = @(M_PI * 2.0);
    spin.duration = 1.9;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [self.blades addAnimation:spin forKey:@"ion_spin"];

    digsPulse(self.lamp, @"ion_lamp", 0.86, 1.16, 0.85, @"transform.scale");
    digsPulse(self.lampHalo, @"ion_halo", 0.85, 1.12, 0.85, @"transform.scale");
}

- (void)updateStateAppearance:(BOOL)on { (void)on; }
@end

#pragma mark - 款式三：双环轨道 —— 深黑底 + 横跨全宽的紫青 ∞ 彩带 + 右环白球

@interface DIGSOrbitRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) CAShapeLayer *ribbonGlow;
@property (nonatomic, strong) CAGradientLayer *ribbonGrad;
@property (nonatomic, strong) CAShapeLayer *ribbonMask;
@property (nonatomic, strong) CAShapeLayer *flow;
@property (nonatomic, strong) CALayer *ball;
@property (nonatomic, strong) CAGradientLayer *ballGrad;
@end

@implementation DIGSOrbitRenderer

static CGPathRef digsInfinityPath(CGSize size) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    NSInteger N = 240;
    CGFloat cx = size.width * 0.5;
    CGFloat cy = size.height * 0.5;
    CGFloat a = size.width * 0.385;
    CGFloat b = size.height * 0.85;
    for (NSInteger i = 0; i <= N; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)N * M_PI * 2.0;
        CGFloat den = 1.0 + sin(t) * sin(t);
        CGFloat x = cx + a * cos(t) / den;
        CGFloat y = cy + b * sin(t) * cos(t) / den;
        if (i == 0) [p moveToPoint:CGPointMake(x, y)];
        else [p addLineToPoint:CGPointMake(x, y)];
    }
    return p.CGPath;
}

- (void)buildArt {
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x141220,1).CGColor,
          (__bridge id)digsColor(0x08070F,1).CGColor],
        CGPointMake(0.0, 0.0), CGPointMake(1.0, 1.0));
    [self.onTrack addSublayer:self.onBg];

    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xB4B8BE,1).CGColor,
          (__bridge id)digsColor(0x878C92,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.offTrack addSublayer:self.offBg];

    // 彩带柔光
    self.ribbonGlow = [CAShapeLayer layer];
    self.ribbonGlow.fillColor = [UIColor clearColor].CGColor;
    self.ribbonGlow.strokeColor = digsColor(0x6A5CFF, 0.20).CGColor;
    self.ribbonGlow.shadowColor = digsColor(0x7A6CFF, 0.55).CGColor;
    self.ribbonGlow.shadowOpacity = 1.0f;
    self.ribbonGlow.shadowOffset = CGSizeMake(0.0, 0.0);
    self.ribbonGlow.lineCap = kCALineCapRound;
    self.ribbonGlow.lineJoin = kCALineJoinRound;
    [self.onTrack addSublayer:self.ribbonGlow];

    // 渐变彩带：紫 → 蓝紫 → 青 → 青绿 → 绿
    self.ribbonGrad = [CAGradientLayer layer];
    self.ribbonGrad.colors = @[
        (__bridge id)digsColor(0x8A34F2, 1).CGColor,
        (__bridge id)digsColor(0x4C4BEA, 1).CGColor,
        (__bridge id)digsColor(0x2BC0D4, 1).CGColor,
        (__bridge id)digsColor(0x2FBE84, 1).CGColor,
        (__bridge id)digsColor(0x2A9553, 1).CGColor
    ];
    self.ribbonGrad.locations = @[@0.0, @0.24, @0.50, @0.72, @1.0];
    self.ribbonGrad.startPoint = CGPointMake(0.02, 0.18);
    self.ribbonGrad.endPoint = CGPointMake(0.98, 0.82);

    self.ribbonMask = [CAShapeLayer layer];
    self.ribbonMask.fillColor = [UIColor clearColor].CGColor;
    self.ribbonMask.strokeColor = [UIColor whiteColor].CGColor;
    self.ribbonMask.lineCap = kCALineCapRound;
    self.ribbonMask.lineJoin = kCALineJoinRound;
    self.ribbonGrad.mask = self.ribbonMask;
    [self.onTrack addSublayer:self.ribbonGrad];

    // 沿 ∞ 流动的流光段
    self.flow = [CAShapeLayer layer];
    self.flow.fillColor = [UIColor clearColor].CGColor;
    self.flow.strokeColor = digsColor(0xFFFFFF, 0.55).CGColor;
    self.flow.lineCap = kCALineCapRound;
    self.flow.strokeStart = 0.0;
    self.flow.strokeEnd = 0.16;
    [self.onTrack addSublayer:self.flow];

    // 右环白球
    self.ball = [CALayer layer];
    self.ball.masksToBounds = YES;
    self.ballGrad = digsRadialGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFFFFF,1).CGColor,
          (__bridge id)digsColor(0xEEEEFF,1).CGColor,
          (__bridge id)digsColor(0xC2C2F0,1).CGColor],
        @[@0.0, @0.55, @1.0], CGPointMake(0.36, 0.32), CGPointMake(0.75, 0.80));
    [self.ball addSublayer:self.ballGrad];
    [self.thumb addSublayer:self.ball];
}

- (void)layoutArt {
    CGSize s = self.artSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    CGRect full = CGRectMake(0.0, 0.0, w, h);
    CGPathRef inf = digsInfinityPath(s);

    self.ribbonGlow.frame = full;
    self.ribbonGlow.path = inf;
    self.ribbonGlow.lineWidth = h * 0.22;
    self.ribbonGlow.shadowRadius = h * 0.10;

    self.ribbonGrad.frame = full;
    self.ribbonMask.frame = full;
    self.ribbonMask.path = inf;
    self.ribbonMask.lineWidth = h * 0.135;

    self.flow.frame = full;
    self.flow.path = inf;
    self.flow.lineWidth = h * 0.125;

    // 流光段沿 ∞ 路径循环移动
    [self.flow removeAnimationForKey:@"orbit_flow_start"];
    [self.flow removeAnimationForKey:@"orbit_flow_end"];
    CABasicAnimation *fs = [CABasicAnimation animationWithKeyPath:@"strokeStart"];
    fs.fromValue = @0.0;
    fs.toValue = @0.84;
    fs.duration = 2.6;
    fs.repeatCount = HUGE_VALF;
    fs.removedOnCompletion = NO;
    fs.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [self.flow addAnimation:fs forKey:@"orbit_flow_start"];
    CABasicAnimation *fe = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    fe.fromValue = @0.16;
    fe.toValue = @1.0;
    fe.duration = 2.6;
    fe.repeatCount = HUGE_VALF;
    fe.removedOnCompletion = NO;
    fe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [self.flow addAnimation:fe forKey:@"orbit_flow_end"];

    // 白球：坐在右环里
    CGFloat d = self.thumbD;
    CGFloat bd = d * 0.37;
    self.ball.bounds = CGRectMake(0.0, 0.0, bd, bd);
    self.ball.cornerRadius = bd * 0.5;
    self.ball.position = CGPointMake(d * 0.5 + d * 0.075, d * 0.5);
    self.ballGrad.frame = self.ball.bounds;
    self.ball.shadowOpacity = 0.0f;

    digsPulse(self.ball, @"orbit_ball", 0.94, 1.05, 1.5, @"transform.scale");
}

- (void)updateStateAppearance:(BOOL)on { (void)on; }
@end

#pragma mark - 注册表

BOOL DIGSIsCustomTheme(NSInteger theme) {
    return DIGSRendererClassForTheme(theme) != Nil;
}

Class DIGSRendererClassForTheme(NSInteger theme) {
    switch (theme) {
        case kDIGSThemeVinyl: return [DIGSVinylRenderer class];
        case kDIGSThemeIon:   return [DIGSIonRenderer class];
        case kDIGSThemeOrbit: return [DIGSOrbitRenderer class];
        default: return Nil;
    }
}

#pragma mark - 预览控件

@interface DIGSStylePreview ()
@property (nonatomic, strong) DIGSStyleRenderer *renderer;
@property (nonatomic, assign) NSInteger theme;
@property (nonatomic, assign) BOOL isOn;
@property (nonatomic, assign) CGRect artRect;
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) CGFloat startProgress;
@property (nonatomic, assign) CGFloat switchWidth;
@end

@implementation DIGSStylePreview

- (instancetype)initWithFrame:(CGRect)frame theme:(NSInteger)theme {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = @"开关实时预览";
    self.accessibilityHint = @"轻点切换，仅预览，不改变系统状态";
    self.isOn = YES;
    self.theme = theme;
    [self rebuildRenderer];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    [self addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
    return self;
}

- (void)dealloc {
    [_renderer remove];
}

- (void)rebuildRenderer {
    if (self.renderer) {
        [self.renderer remove];
        self.renderer = nil;
    }
    Class cls = DIGSRendererClassForTheme(self.theme);
    if (!cls) return;
    self.renderer = [[cls alloc] initWithTheme:self.theme];
    [self.layer addSublayer:self.renderer.root];
    [self rendererLayout];
    [self.renderer setOn:self.isOn animated:NO];
}

- (void)rendererLayout {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    if (w < 4.0 || h < 4.0 || !self.renderer) return;
    CGFloat width = MIN(342.0, MAX(0.0, w - 8.0));
    CGFloat height = MIN(98.0, width * 0.35);
    CGRect art = CGRectMake((w - width) * 0.5, (h - height) * 0.5, width, height);
    self.artRect = art;
    self.switchWidth = MIN(width, height * 1.66);
    [self.renderer layoutWithSize:art.size];
    self.renderer.root.position = CGPointMake(CGRectGetMidX(art), CGRectGetMidY(art));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self rendererLayout];
}

- (void)setTheme:(NSInteger)theme {
    if (_theme == theme && self.renderer) return;
    _theme = theme;
    [self rebuildRenderer];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    _isOn = on;
    self.accessibilityValue = on ? @"ON，已开启（仅预览）" : @"OFF，已关闭（仅预览）";
    [self.renderer setOn:on animated:animated];
}

- (void)handleTap:(UITapGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) return;
    [self setOn:!self.isOn animated:YES];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    if (!self.renderer) return;
    CGFloat ah = self.artRect.size.height;
    CGFloat aw = self.switchWidth > 0.0 ? self.switchWidth : MIN(self.artRect.size.width, ah * 1.66);
    CGFloat inset = MAX(1.0, ah * 0.055);
    CGFloat thumbD = MAX(4.0, ah - inset * 2.0);
    CGFloat travel = MAX(1.0, aw - thumbD - inset * 2.0);
    CGPoint t = [gr translationInView:self];
    if (gr.state == UIGestureRecognizerStateBegan) {
        self.dragging = YES;
        self.startProgress = self.isOn ? 1.0 : 0.0;
    }
    CGFloat p = MAX(0.0, MIN(1.0, self.startProgress + t.x / travel));
    if (gr.state == UIGestureRecognizerStateChanged) {
        [self.renderer setInteractiveProgress:p];
    } else if (gr.state == UIGestureRecognizerStateEnded || gr.state == UIGestureRecognizerStateCancelled) {
        self.dragging = NO;
        BOOL on = (p >= 0.5);
        self.isOn = on;
        [self.renderer setOn:on animated:YES];
        self.accessibilityValue = on ? @"ON，已开启（仅预览）" : @"OFF，已关闭（仅预览）";
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
}

@end
