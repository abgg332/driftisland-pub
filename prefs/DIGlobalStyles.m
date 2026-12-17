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
    self.inset = MAX(1.0, size.height * 0.055);
    self.thumbD = MAX(4.0, size.height - self.inset * 2.0);
    self.travel = MAX(0.0, size.width - self.thumbD - self.inset * 2.0);
    self.root.bounds = CGRectMake(0.0, 0.0, size.width, size.height);
    CGRect bounds = CGRectMake(0.0, 0.0, size.width, size.height);
    self.onTrack.frame = bounds;
    self.offTrack.frame = bounds;
    self.onTrack.cornerRadius = size.height * 0.5;
    self.offTrack.cornerRadius = size.height * 0.5;
    [self layoutArt];
    self.laidOut = YES;
    [self updateStateAppearance:self.isOn];
    [self syncVisual];
}

- (CGPoint)thumbCenterForProgress:(CGFloat)progress {
    CGFloat p = MAX(0.0, MIN(1.0, progress));
    return CGPointMake(self.inset + self.thumbD * 0.5 + self.travel * p, self.boundsSize.height * 0.5);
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

#pragma mark - 款式一：黑胶唱针（Vinyl Tonearm）—— 橙黄胶囊 + 唱针臂 + 旋转黑胶唱片

@interface DIGSVinylRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) CALayer *armPivot;      // 唱针臂（画在轨道上，转轴在左）
@property (nonatomic, strong) CAShapeLayer *armShape;
@property (nonatomic, strong) CAShapeLayer *armHead;
@property (nonatomic, strong) CALayer *disc;          // 唱片（画在滑块上）
@property (nonatomic, strong) CAShapeLayer *grooves;
@property (nonatomic, strong) CAShapeLayer *discLabel;
@property (nonatomic, strong) CAShapeLayer *spindle;
@end

@implementation DIGSVinylRenderer

- (void)buildArt {
    // 开启态：橙黄→琥珀渐变轨道
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFD24A,1).CGColor,
          (__bridge id)digsColor(0xFFB020,1).CGColor,
          (__bridge id)digsColor(0xF5770C,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 0.6));
    [self.onTrack addSublayer:self.onBg];

    // 关闭态：冷灰轨道
    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x9AA0A6,1).CGColor,
          (__bridge id)digsColor(0x6B7075,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.offTrack addSublayer:self.offBg];

    // 唱针臂（两段：细长臂 + 针头），转轴在左端
    self.armPivot = [CALayer layer];
    self.armShape = [CAShapeLayer layer];
    self.armShape.fillColor = digsColor(0x2B2B2E,1).CGColor;
    self.armShape.strokeColor = digsColor(0x5A5A5E,1).CGColor;
    self.armShape.lineWidth = 0.6;
    [self.armPivot addSublayer:self.armShape];
    self.armHead = [CAShapeLayer layer];
    self.armHead.fillColor = digsColor(0xD9D9DE,1).CGColor;
    [self.armPivot addSublayer:self.armHead];
    [self.onTrack addSublayer:self.armPivot];

    // 唱片：黑胶圆盘 + 纹路 + 橙红标签 + 中心孔
    self.disc = [CALayer layer];
    self.disc.masksToBounds = YES;
    self.disc.backgroundColor = digsColor(0x141214,1).CGColor;
    [self.thumb addSublayer:self.disc];

    self.grooves = [CAShapeLayer layer];
    self.grooves.fillColor = [UIColor clearColor].CGColor;
    self.grooves.strokeColor = digsColor(0x4A3A2E,0.85).CGColor;
    self.grooves.lineWidth = 0.7;
    [self.disc addSublayer:self.grooves];

    self.discLabel = [CAShapeLayer layer];
    self.discLabel.fillColor = digsColor(0xFF5A2A,1).CGColor;
    [self.disc addSublayer:self.discLabel];

    self.spindle = [CAShapeLayer layer];
    self.spindle.fillColor = digsColor(0xF6E7D8,1).CGColor;
    [self.disc addSublayer:self.spindle];
}

- (void)layoutArt {
    CGSize s = self.boundsSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    // 唱针臂：转轴位于左侧 1/4 处，向右下指向唱片
    CGPoint pivot = CGPointMake(w * 0.17, h * 0.30);
    self.armPivot.anchorPoint = CGPointMake(0, 0);
    self.armPivot.position = pivot;
    CGFloat armLen = h * 0.72;
    self.armShape.frame = CGRectMake(0, 0, armLen, h * 0.16);
    UIBezierPath *arm = [UIBezierPath bezierPath];
    [arm moveToPoint:CGPointMake(0, h*0.02)];
    [arm addLineToPoint:CGPointMake(armLen*0.82, h*0.10)];
    [arm addLineToPoint:CGPointMake(armLen, h*0.155)];
    [arm addLineToPoint:CGPointMake(armLen*0.86, h*0.155)];
    [arm addLineToPoint:CGPointMake(0, h*0.085)];
    [arm closePath];
    self.armShape.path = arm.CGPath;
    self.armHead.frame = CGRectMake(armLen*0.84, h*0.11, h*0.16, h*0.16);
    self.armHead.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,h*0.16,h*0.16)].CGPath;
    self.armPivot.transform = CATransform3DMakeRotation(0.0, 0, 0, 1);

    // 唱片盘铺满滑块
    CGFloat d = self.thumbD;
    self.disc.frame = CGRectMake(0, 0, d, d);
    self.disc.cornerRadius = d * 0.5;
    UIBezierPath *gr = [UIBezierPath bezierPath];
    for (NSInteger i = 1; i <= 4; i++) {
        CGFloat r = d * (0.22 + i * 0.062);
        [gr moveToPoint:CGPointMake(d*0.5 + r, d*0.5)];
        [gr addArcWithCenter:CGPointMake(d*0.5, d*0.5) radius:r startAngle:0 endAngle:M_PI*2 clockwise:YES];
    }
    self.grooves.frame = self.disc.bounds;
    self.grooves.path = gr.CGPath;
    CGFloat lr = d * 0.20;
    self.discLabel.frame = CGRectMake(0,0,d,d);
    self.discLabel.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(d*0.5-lr, d*0.5-lr, lr*2, lr*2)].CGPath;
    CGFloat sr = d * 0.045;
    self.spindle.frame = CGRectMake(0,0,d,d);
    self.spindle.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(d*0.5-sr, d*0.5-sr, sr*2, sr*2)].CGPath;

    // 唱片持续旋转（实时动态）
    [self.disc removeAnimationForKey:@"vinyl_spin"];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0; spin.toValue = @(M_PI*2);
    spin.duration = 2.6; spin.repeatCount = HUGE_VALF; spin.removedOnCompletion = NO;
    [self.disc addAnimation:spin forKey:@"vinyl_spin"];
}

- (void)applyThumbProgress:(CGFloat)progress {
    // 音柱随滑动抬起：越接近关闭，唱针抬得越高
    CGFloat angle = (1.0 - progress) * 0.22;
    self.armPivot.transform = CATransform3DMakeRotation(angle, 0, 0, 1);
}

- (void)updateStateAppearance:(BOOL)on {
    // 唱针落在唱片 / 抬起：轻微摆动
    [self.armPivot removeAnimationForKey:@"arm_idle"];
    CABasicAnimation *sway = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    CGFloat base = on ? 0.0 : 0.22;
    sway.fromValue = @(base - 0.02);
    sway.toValue = @(base + 0.02);
    sway.duration = on ? 0.9 : 1.6;
    sway.autoreverses = YES; sway.repeatCount = HUGE_VALF; sway.removedOnCompletion = NO;
    [self.armPivot addAnimation:sway forKey:@"arm_idle"];
}
@end

#pragma mark - 款式二：离子涡轮（Ion Turbine）—— 深青黑底 + ON 能量环 + 十二叶青绿涡轮

@interface DIGSIonRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) CATextLayer *stateLabel;   // ON / OFF
@property (nonatomic, strong) CAShapeLayer *halo;         // 轨道里的能量环
@property (nonatomic, strong) CALayer *turbine;          // 涡轮（滑块上）
@property (nonatomic, strong) CAShapeLayer *blades;      // 十二叶片
@property (nonatomic, strong) CAShapeLayer *ring;        // 外环
@property (nonatomic, strong) CAGradientLayer *core;     // 发光核心
@end

@implementation DIGSIonRenderer

- (void)buildArt {
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x0E2A2B,1).CGColor,
          (__bridge id)digsColor(0x123C3A,1).CGColor,
          (__bridge id)digsColor(0x0B2224,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.onTrack addSublayer:self.onBg];

    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x3A3F42,1).CGColor,
          (__bridge id)digsColor(0x262B2D,1).CGColor],
        CGPointMake(0, 0), CGPointMake(1, 1));
    [self.offTrack addSublayer:self.offBg];

    // ON / OFF 文字
    self.stateLabel = [CATextLayer layer];
    self.stateLabel.font = (__bridge CFTypeRef)@"Helvetica-Bold";
    self.stateLabel.fontSize = 10;
    self.stateLabel.alignmentMode = kCAAlignmentCenter;
    self.stateLabel.contentsScale = [UIScreen mainScreen].scale;
    [self.onTrack addSublayer:self.stateLabel];

    // 能量环（轨道内，绕文字）
    self.halo = [CAShapeLayer layer];
    self.halo.fillColor = [UIColor clearColor].CGColor;
    self.halo.strokeColor = digsColor(0x2FE0C8,0.55).CGColor;
    self.halo.lineWidth = 1.0;
    self.halo.lineDashPattern = @[@2, @4];
    [self.onTrack addSublayer:self.halo];

    // 涡轮滑块
    self.turbine = [CALayer layer];
    [self.thumb addSublayer:self.turbine];

    self.ring = [CAShapeLayer layer];
    self.ring.fillColor = digsColor(0x0A1E20,1).CGColor;
    self.ring.strokeColor = digsColor(0x3FE6CE,0.9).CGColor;
    self.ring.lineWidth = 1.6;
    [self.turbine addSublayer:self.ring];

    self.blades = [CAShapeLayer layer];
    self.blades.fillColor = digsColor(0x3FE6CE,0.92).CGColor;
    [self.turbine addSublayer:self.blades];

    self.core = digsRadialGradient(CGRectZero,
        @[(__bridge id)digsColor(0xE8FFFB,1).CGColor,
          (__bridge id)digsColor(0x4FEAD2,1).CGColor,
          (__bridge id)digsColor(0x1B8C86,0).CGColor],
        @[@0, @0.35, @1], CGPointMake(0.5,0.5), CGPointMake(1,1));
    [self.turbine addSublayer:self.core];
}

- (void)layoutArt {
    CGSize s = self.boundsSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    // 左侧文字 + 能量环
    CGFloat labelW = w * 0.34;
    self.stateLabel.frame = CGRectMake(h*0.1, h*0.5-7, labelW, 14);
    self.halo.frame = CGRectMake(h*0.12, h*0.5-h*0.30, h*0.60, h*0.60);
    self.halo.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,h*0.60,h*0.60)].CGPath;

    // 涡轮铺满滑块
    CGFloat d = self.thumbD;
    self.turbine.frame = CGRectMake(0, 0, d, d);
    self.ring.frame = self.turbine.bounds;
    self.ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.8,0.8,d-1.6,d-1.6)].CGPath;

    // 十二片涡轮叶片
    UIBezierPath *bp = [UIBezierPath bezierPath];
    NSInteger blades = 12;
    CGFloat cx = d*0.5, cy = d*0.5;
    CGFloat r0 = d*0.14, r1 = d*0.40;
    for (NSInteger i = 0; i < blades; i++) {
        CGFloat a = (CGFloat)i / blades * M_PI * 2.0;
        CGFloat a2 = a + 0.34;
        [bp moveToPoint:CGPointMake(cx + cos(a)*r0,  cy + sin(a)*r0)];
        [bp addLineToPoint:CGPointMake(cx + cos(a)*r1,  cy + sin(a)*r1)];
        [bp addQuadCurveToPoint:CGPointMake(cx + cos(a2)*r0, cy + sin(a2)*r0)
                   controlPoint:CGPointMake(cx + cos(a+0.17)*r1*1.02, cy + sin(a+0.17)*r1*1.02)];
        [bp closePath];
    }
    self.blades.frame = self.turbine.bounds;
    self.blades.path = bp.CGPath;

    CGFloat cr = d*0.20;
    self.core.frame = CGRectMake(cx-cr, cy-cr, cr*2, cr*2);

    // 涡轮持续旋转 + 核心呼吸（实时动态）
    [self.blades removeAnimationForKey:@"ion_spin"];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0; spin.toValue = @(M_PI*2);
    spin.duration = 1.8; spin.repeatCount = HUGE_VALF; spin.removedOnCompletion = NO;
    [self.blades addAnimation:spin forKey:@"ion_spin"];
    [self.ring removeAnimationForKey:@"ion_ring"];
    CABasicAnimation *rs = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    rs.fromValue = @0; rs.toValue = @(-M_PI*2);
    rs.duration = 4.0; rs.repeatCount = HUGE_VALF; rs.removedOnCompletion = NO;
    [self.ring addAnimation:rs forKey:@"ion_ring"];
    digsPulse(self.core, @"ion_core", 0.85, 1.12, 0.9, @"transform.scale");
}

- (void)updateStateAppearance:(BOOL)on {
    self.stateLabel.string = on ? @"ON" : @"OFF";
    self.stateLabel.foregroundColor = on ? digsColor(0x4FEAD2,1).CGColor : digsColor(0x8A9095,1).CGColor;
    self.halo.opacity = on ? 1.0f : 0.0f;
    self.blades.opacity = on ? 1.0f : 0.55f;
    self.core.opacity = on ? 1.0f : 0.35f;
}
@end

#pragma mark - 款式三：双环轨道（Dual Ribbon Orbit）—— 纯黑底 + 紫青 ∞ 交织彩带 + 流光 + 银白球

@interface DIGSOrbitRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CAGradientLayer *onBg;
@property (nonatomic, strong) CAGradientLayer *offBg;
@property (nonatomic, strong) CAShapeLayer *ribbonA;   // 紫色彩带 ∞
@property (nonatomic, strong) CAShapeLayer *ribbonB;   // 青色彩带 ∞
@property (nonatomic, strong) CAShapeLayer *glowA;
@property (nonatomic, strong) CAShapeLayer *glowB;
@property (nonatomic, strong) CALayer *flowDot;        // 沿环流动的流光点
@property (nonatomic, strong) CALayer *ball;           // 银白球（滑块上）
@property (nonatomic, strong) CAGradientLayer *ballGrad;
@end

@implementation DIGSOrbitRenderer

static CGPathRef digsInfinityPath(CGRect rect) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    NSInteger N = 260;
    CGFloat cx = CGRectGetMidX(rect), cy = CGRectGetMidY(rect);
    CGFloat a = rect.size.width * 0.48;
    CGFloat b = rect.size.height * 0.86;
    for (NSInteger i = 0; i <= N; i++) {
        CGFloat t = (CGFloat)i / N * M_PI * 2.0;
        CGFloat den = 1.0 + sin(t)*sin(t);
        CGFloat x = cx + a * cos(t) / den;
        CGFloat y = cy + b * sin(t) * cos(t) / den;
        if (i == 0) [p moveToPoint:CGPointMake(x, y)];
        else [p addLineToPoint:CGPointMake(x, y)];
    }
    return p.CGPath;
}

- (void)buildArt {
    self.onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x1A1A1C,1).CGColor,
          (__bridge id)digsColor(0x0B0B0D,1).CGColor],
        CGPointMake(0,0), CGPointMake(1,1));
    [self.onTrack addSublayer:self.onBg];

    self.offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x8C8C90,1).CGColor,
          (__bridge id)digsColor(0x5E5E62,1).CGColor],
        CGPointMake(0,0), CGPointMake(1,1));
    [self.offTrack addSublayer:self.offBg];

    self.glowA = [CAShapeLayer layer];
    self.glowA.fillColor = [UIColor clearColor].CGColor;
    self.glowA.strokeColor = digsColor(0xA24BFF,0.45).CGColor;
    self.glowA.lineWidth = 5.0;
    self.glowA.shadowColor = digsColor(0xA24BFF,0.9).CGColor;
    self.glowA.shadowRadius = 6;
    [self.onTrack addSublayer:self.glowA];

    self.ribbonA = [CAShapeLayer layer];
    self.ribbonA.fillColor = [UIColor clearColor].CGColor;
    self.ribbonA.strokeColor = digsColor(0xB14CFF,1).CGColor;
    self.ribbonA.lineWidth = 2.6;
    self.ribbonA.lineCap = kCALineCapRound;
    [self.onTrack addSublayer:self.ribbonA];

    self.glowB = [CAShapeLayer layer];
    self.glowB.fillColor = [UIColor clearColor].CGColor;
    self.glowB.strokeColor = digsColor(0x1FE0A8,0.45).CGColor;
    self.glowB.lineWidth = 5.0;
    self.glowB.shadowColor = digsColor(0x1FE0A8,0.9).CGColor;
    self.glowB.shadowRadius = 6;
    [self.onTrack addSublayer:self.glowB];

    self.ribbonB = [CAShapeLayer layer];
    self.ribbonB.fillColor = [UIColor clearColor].CGColor;
    self.ribbonB.strokeColor = digsColor(0x2BE8B0,1).CGColor;
    self.ribbonB.lineWidth = 2.6;
    self.ribbonB.lineCap = kCALineCapRound;
    [self.onTrack addSublayer:self.ribbonB];

    // 流光点
    self.flowDot = [CALayer layer];
    self.flowDot.backgroundColor = digsColor(0xFFFFFF,0.95).CGColor;
    self.flowDot.shadowColor = digsColor(0x9FFFE0,1).CGColor;
    self.flowDot.shadowRadius = 5;
    [self.onTrack addSublayer:self.flowDot];

    // 银白球
    self.ball = [CALayer layer];
    self.ball.masksToBounds = YES;
    self.ballGrad = digsRadialGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFFFFF,1).CGColor,
          (__bridge id)digsColor(0xE4E6EA,1).CGColor,
          (__bridge id)digsColor(0xA8ACB4,1).CGColor],
        @[@0, @0.6, @1], CGPointMake(0.34,0.30), CGPointMake(0.7,0.75));
    [self.ball addSublayer:self.ballGrad];
    [self.thumb addSublayer:self.ball];
}

- (void)layoutArt {
    CGSize s = self.boundsSize;
    CGFloat w = s.width, h = s.height;
    self.onBg.frame = self.onTrack.bounds;
    self.offBg.frame = self.offTrack.bounds;

    CGRect infRect = CGRectMake(h*0.18, h*0.12, w*0.50, h*0.76);
    CGPathRef inf = digsInfinityPath(infRect);
    for (CAShapeLayer *l in @[self.glowA, self.ribbonA, self.glowB, self.ribbonB]) {
        l.frame = self.onTrack.bounds;
        l.path = inf;
    }
    // 两条彩带各微微反向缩放，营造"彩带交替"
    [self.ribbonA removeAnimationForKey:@"rib_breathe_a"];
    [self.ribbonB removeAnimationForKey:@"rib_breathe_b"];
    digsPulse(self.ribbonA, @"rib_breathe_a", 0.96, 1.03, 1.6, @"transform.scale.y");
    digsPulse(self.ribbonB, @"rib_breathe_b", 1.03, 0.96, 1.6, @"transform.scale.y");

    // 流光点沿 ∞ 路径循环
    CGFloat dd = 3.2;
    self.flowDot.bounds = CGRectMake(0, 0, dd, dd);
    self.flowDot.cornerRadius = dd*0.5;
    [self.flowDot removeAnimationForKey:@"orbit_flow"];
    CAKeyframeAnimation *flow = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    flow.path = inf;
    flow.duration = 3.2;
    flow.repeatCount = HUGE_VALF;
    flow.calculationMode = kCAAnimationPaced;
    [self.flowDot addAnimation:flow forKey:@"orbit_flow"];

    // 银白球铺满滑块
    CGFloat d = self.thumbD;
    self.ball.frame = CGRectMake(0, 0, d, d);
    self.ball.cornerRadius = d*0.5;
    self.ballGrad.frame = self.ball.bounds;
}

- (void)updateStateAppearance:(BOOL)on {
    CGFloat op = on ? 1.0f : 0.0f;
    self.glowA.opacity = op; self.ribbonA.opacity = op;
    self.glowB.opacity = op; self.ribbonB.opacity = op;
    self.flowDot.opacity = op;
}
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
    CGFloat trackW = MAX(1.0, self.artRect.size.width);
    CGFloat inset = MAX(1.0, self.artRect.size.height * 0.055);
    CGFloat thumbD = MAX(4.0, self.artRect.size.height - inset * 2.0);
    CGFloat travel = MAX(1.0, trackW - thumbD - inset * 2.0);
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
