#import "DIGlobalStyles.h"
#import <math.h>

static UIColor *digsColor(uint32_t rgb, CGFloat a) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0
                           alpha:a];
}

static void digsSpin(CALayer *layer, NSString *key, CFTimeInterval duration, BOOL reverse) {
    if (!layer || duration <= 0.05) return;
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @(0.0);
    spin.toValue = @(reverse ? -M_PI * 2.0 : M_PI * 2.0);
    spin.duration = duration;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [layer addAnimation:spin forKey:key];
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

static CAShapeLayer *digsCircle(CGRect frame, UIColor *color) {
    CAShapeLayer *s = [CAShapeLayer layer];
    s.frame = frame;
    s.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, frame.size.width, frame.size.height)].CGPath;
    s.fillColor = color.CGColor;
    return s;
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

#pragma mark - 款式一：黑胶唱片（Vinyl Record）

@interface DIGSVinylRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CALayer *spinLayer;
@property (nonatomic, strong) CAGradientLayer *discBg;
@property (nonatomic, strong) NSMutableArray<CAShapeLayer *> *grooves;
@property (nonatomic, strong) CAGradientLayer *labelLayer;
@property (nonatomic, strong) CAShapeLayer *holeLayer;
@property (nonatomic, strong) CAShapeLayer *highlightArc;
@property (nonatomic, strong) CAShapeLayer *tintLayer;
@property (nonatomic, strong) CAGradientLayer *glintLayer;
@property (nonatomic, strong) CALayer *onArm;
@property (nonatomic, strong) CALayer *offArm;
@end

@implementation DIGSVinylRenderer

- (void)buildArt {
    self.grooves = [NSMutableArray array];

    /* 轨道 ON：暖金黑胶唱盘 */
    CAGradientLayer *onBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFE2A8, 1).CGColor,
          (__bridge id)digsColor(0xF5B155, 1).CGColor,
          (__bridge id)digsColor(0xDE8B30, 1).CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    onBg.name = @"deckOn";
    [self.onTrack addSublayer:onBg];

    CAGradientLayer *onSheen = digsLinearGradient(CGRectZero,
        @[(__bridge id)[UIColor colorWithWhite:1 alpha:0.50].CGColor,
          (__bridge id)[UIColor colorWithWhite:1 alpha:0.0].CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    onSheen.name = @"sheenOn";
    [self.onTrack addSublayer:onSheen];

    CAShapeLayer *onRim = [CAShapeLayer layer];
    onRim.name = @"rimOn";
    onRim.fillColor = [UIColor clearColor].CGColor;
    onRim.strokeColor = digsColor(0xFFF3D2, 0.85).CGColor;
    onRim.lineWidth = 1.0;
    [self.onTrack addSublayer:onRim];

    /* 轨道 OFF：深胡桃木色 */
    CAGradientLayer *offBg = digsLinearGradient(CGRectZero,
        @[(__bridge id)digsColor(0x4A3931, 1).CGColor,
          (__bridge id)digsColor(0x2C211C, 1).CGColor,
          (__bridge id)digsColor(0x17100D, 1).CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    offBg.name = @"deckOff";
    [self.offTrack addSublayer:offBg];

    CAGradientLayer *offSheen = digsLinearGradient(CGRectZero,
        @[(__bridge id)[UIColor colorWithWhite:1 alpha:0.16].CGColor,
          (__bridge id)[UIColor colorWithWhite:1 alpha:0.0].CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    offSheen.name = @"sheenOff";
    [self.offTrack addSublayer:offSheen];

    CAShapeLayer *offRim = [CAShapeLayer layer];
    offRim.name = @"rimOff";
    offRim.fillColor = [UIColor clearColor].CGColor;
    offRim.strokeColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
    offRim.lineWidth = 0.9;
    [self.offTrack addSublayer:offRim];

    /* 唱针臂：开=深铜色压在唱片上，关=浅色停在右侧 */
    self.onArm = [self armLayerWithColor:digsColor(0x5A3315, 0.92)];
    self.offArm = [self armLayerWithColor:digsColor(0xC9B69E, 0.55)];
    [self.onTrack addSublayer:self.onArm];
    [self.offTrack addSublayer:self.offArm];

    /* 轨道滑过的高光扫光 */
    self.glintLayer = digsLinearGradient(CGRectZero,
        @[(__bridge id)[UIColor colorWithWhite:1 alpha:0.0].CGColor,
          (__bridge id)[UIColor colorWithWhite:1 alpha:0.32].CGColor,
          (__bridge id)[UIColor colorWithWhite:1 alpha:0.0].CGColor],
        CGPointMake(0.0, 0.5), CGPointMake(1.0, 0.5));
    [self.onTrack addSublayer:self.glintLayer];

    /* 拇指：黑胶唱片 */
    self.spinLayer = [CALayer layer];
    self.spinLayer.masksToBounds = YES;
    [self.thumb addSublayer:self.spinLayer];

    self.discBg = digsRadialGradient(CGRectZero,
        @[(__bridge id)digsColor(0x3C3C45, 1).CGColor,
          (__bridge id)digsColor(0x18181D, 1).CGColor,
          (__bridge id)digsColor(0x08080B, 1).CGColor],
        @[@0.0, @0.62, @1.0], CGPointMake(0.38, 0.34), CGPointMake(1.0, 1.0));
    self.discBg.masksToBounds = YES;
    [self.spinLayer addSublayer:self.discBg];

    for (int i = 0; i < 5; i++) {
        CAShapeLayer *g = [CAShapeLayer layer];
        g.fillColor = [UIColor clearColor].CGColor;
        g.strokeColor = [UIColor colorWithWhite:1 alpha:(0.055 + i * 0.014)].CGColor;
        g.lineWidth = 0.8;
        [self.spinLayer addSublayer:g];
        [self.grooves addObject:g];
    }

    self.labelLayer = digsRadialGradient(CGRectZero,
        @[(__bridge id)digsColor(0xFFC066, 1).CGColor,
          (__bridge id)digsColor(0xF05E32, 1).CGColor,
          (__bridge id)digsColor(0xC2301D, 1).CGColor],
        @[@0.0, @0.55, @1.0], CGPointMake(0.42, 0.36), CGPointMake(1.0, 1.0));
    self.labelLayer.masksToBounds = YES;
    [self.spinLayer addSublayer:self.labelLayer];

    self.holeLayer = digsCircle(CGRectZero, digsColor(0x120D0B, 1.0));
    [self.spinLayer addSublayer:self.holeLayer];

    self.highlightArc = [CAShapeLayer layer];
    self.highlightArc.fillColor = [UIColor clearColor].CGColor;
    self.highlightArc.strokeColor = [UIColor colorWithWhite:1 alpha:0.42].CGColor;
    self.highlightArc.lineCap = kCALineCapRound;
    [self.spinLayer addSublayer:self.highlightArc];

    self.tintLayer = digsCircle(CGRectZero, [[UIColor blackColor] colorWithAlphaComponent:0.22]);
    [self.spinLayer addSublayer:self.tintLayer];

    digsSpin(self.spinLayer, @"digs_vinyl_spin", 3.4, NO);
    digsPulse(self.glintLayer, @"digs_vinyl_glint_pulse", 0.9, 1.1, 2.6, @"transform.scale.x");
}

- (CALayer *)armLayerWithColor:(UIColor *)color {
    CALayer *holder = [CALayer layer];
    holder.backgroundColor = [UIColor clearColor].CGColor;
    CAShapeLayer *arm = [CAShapeLayer layer];
    arm.name = @"arm";
    arm.fillColor = [UIColor clearColor].CGColor;
    arm.strokeColor = color.CGColor;
    arm.lineWidth = 2.0;
    arm.lineCap = kCALineCapRound;
    [holder addSublayer:arm];
    CAShapeLayer *pivot = [CAShapeLayer layer];
    pivot.name = @"pivot";
    pivot.fillColor = color.CGColor;
    [holder addSublayer:pivot];
    return holder;
}

- (void)layoutArt {
    CGFloat w = self.boundsSize.width, h = self.boundsSize.height;
    CGFloat d = self.thumbD;

    for (CALayer *track in @[self.onTrack, self.offTrack]) {
        for (CALayer *l in track.sublayers) {
            if ([l.name isEqualToString:@"deckOn"] || [l.name isEqualToString:@"deckOff"]) {
                l.frame = CGRectMake(0, 0, w, h);
            } else if ([l.name isEqualToString:@"sheenOn"] || [l.name isEqualToString:@"sheenOff"]) {
                l.frame = CGRectMake(0, 0, w, h * 0.55);
                if ([l isKindOfClass:[CAGradientLayer class]]) {
                    ((CAGradientLayer *)l).cornerRadius = h * 0.275;
                }
            } else if ([l.name isEqualToString:@"rimOn"] || [l.name isEqualToString:@"rimOff"]) {
                CAShapeLayer *s = (CAShapeLayer *)l;
                s.frame = CGRectMake(0, 0, w, h);
                s.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, w, h), 0.8, 0.8)
                                                    cornerRadius:(h - 1.6) * 0.5].CGPath;
            }
        }
    }
    self.glintLayer.frame = CGRectMake(-w * 0.35, 0, w * 0.35, h);

    /* 唱臂几何 */
    CGFloat pivotX = w - h * 0.24, pivotY = h * 0.26;
    CGFloat armLen = h * 0.46;
    [self layoutArm:self.onArm pivot:CGPointMake(pivotX, pivotY) length:armLen];
    [self layoutArm:self.offArm pivot:CGPointMake(pivotX, pivotY) length:armLen * 0.86];

    /* 拇指唱片 */
    CGFloat r = d * 0.5;
    self.spinLayer.bounds = CGRectMake(0, 0, d, d);
    self.spinLayer.position = CGPointMake(r, r);
    self.spinLayer.cornerRadius = r;
    self.discBg.frame = CGRectMake(0, 0, d, d);
    self.discBg.cornerRadius = r;
    for (NSUInteger i = 0; i < self.grooves.count; i++) {
        CAShapeLayer *g = self.grooves[i];
        CGFloat inset = d * (0.055 + i * 0.032);
        g.frame = CGRectInset(CGRectMake(0, 0, d, d), inset, inset);
        CGFloat gd = d - inset * 2;
        g.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.4, 0.4, gd - 0.8, gd - 0.8)].CGPath;
    }
    CGFloat labelD = d * 0.36;
    self.labelLayer.frame = CGRectMake(r - labelD * 0.5, r - labelD * 0.5, labelD, labelD);
    self.labelLayer.cornerRadius = labelD * 0.5;
    CGFloat holeD = d * 0.075;
    self.holeLayer.frame = CGRectMake(r - holeD * 0.5, r - holeD * 0.5, holeD, holeD);
    self.holeLayer.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, holeD, holeD)].CGPath;
    self.highlightArc.frame = CGRectMake(0, 0, d, d);
    UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:CGPointMake(r, r)
                                                       radius:d * 0.38
                                                   startAngle:-2.35
                                                     endAngle:-1.1
                                                    clockwise:YES];
    self.highlightArc.path = arc.CGPath;
    self.highlightArc.lineWidth = MAX(1.0, d * 0.04);
    self.tintLayer.frame = CGRectMake(0, 0, d, d);
    self.tintLayer.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, d, d)].CGPath;

    /* 扫光动画根据宽度重建 */
    [self.glintLayer removeAnimationForKey:@"digs_vinyl_glint_move"];
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position.x"];
    move.fromValue = @(-w * 0.2);
    move.toValue = @(w * 1.2);
    move.duration = 2.9;
    move.repeatCount = HUGE_VALF;
    move.removedOnCompletion = NO;
    move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.glintLayer addAnimation:move forKey:@"digs_vinyl_glint_move"];
}

- (void)layoutArm:(CALayer *)holder pivot:(CGPoint)pivot length:(CGFloat)length {
    CGFloat box = MAX(12.0, length * 1.25);
    holder.bounds = CGRectMake(0, 0, box, box);
    holder.position = pivot;
    CAShapeLayer *arm = nil;
    CAShapeLayer *dot = nil;
    for (CALayer *l in holder.sublayers) {
        if ([l isKindOfClass:[CAShapeLayer class]] && [l.name isEqualToString:@"arm"]) arm = (CAShapeLayer *)l;
        if ([l isKindOfClass:[CAShapeLayer class]] && [l.name isEqualToString:@"pivot"]) dot = (CAShapeLayer *)l;
    }
    if (!arm || !dot) return;
    CGPoint c = CGPointMake(box * 0.5, box * 0.5);
    CGFloat armLen = length * 0.86;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:c];
    [p addLineToPoint:CGPointMake(c.x - armLen, c.y - armLen * 0.16)];
    arm.frame = CGRectMake(0, 0, box, box);
    arm.path = p.CGPath;
    arm.lineWidth = MAX(1.2, box * 0.055);
    CGFloat pd = MAX(2.4, box * 0.14);
    dot.frame = CGRectMake(c.x - pd * 0.5, c.y - pd * 0.5, pd, pd);
    dot.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, pd, pd)].CGPath;
    [holder removeAnimationForKey:@"digs_arm_sway"];
    CABasicAnimation *sway = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    sway.fromValue = @(-0.14);
    sway.toValue = @(-0.02);
    sway.autoreverses = YES;
    sway.duration = 1.7;
    sway.repeatCount = HUGE_VALF;
    sway.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [holder addAnimation:sway forKey:@"digs_arm_sway"];
}

- (void)applyThumbProgress:(CGFloat)progress {
    self.tintLayer.opacity = (float)(0.24 * (1.0 - progress));
}

- (void)updateStateAppearance:(BOOL)on {
    (void)on;
}
@end

#pragma mark - 款式二：离子漩涡（Ion Vortex）

static void digsSpinFrom(CALayer *layer, NSString *key, CFTimeInterval duration, BOOL reverse, CGFloat startAngle) {
    if (!layer || duration <= 0.05) return;
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @(startAngle);
    spin.toValue = @(startAngle + (reverse ? -M_PI * 2.0 : M_PI * 2.0));
    spin.duration = duration;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [layer addAnimation:spin forKey:key];
}

static CGPathRef digsEllipsePath(CGFloat centerX, CGFloat centerY, CGFloat rw, CGFloat rh) {
    return [UIBezierPath bezierPathWithOvalInRect:CGRectMake(centerX - rw * 0.5, centerY - rh * 0.5, rw, rh)].CGPath;
}

@interface DIGSIonRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CALayer *onThumb;
@property (nonatomic, strong) CALayer *offThumb;
@end

@implementation DIGSIonRenderer

- (void)buildArt {
    [self buildVortexTrack:self.onTrack on:YES];
    [self buildVortexTrack:self.offTrack on:NO];
    self.onThumb = [self buildOrb:YES];
    self.offThumb = [self buildOrb:NO];
    self.offThumb.opacity = 0.0f;
    [self.thumb addSublayer:self.offThumb];
    [self.thumb addSublayer:self.onThumb];
}

- (void)buildVortexTrack:(CALayer *)track on:(BOOL)on {
    CAGradientLayer *bg = digsLinearGradient(CGRectMake(0, 0, 220, 100),
        on ? @[(__bridge id)digsColor(0x0A1B44, 1).CGColor,
               (__bridge id)digsColor(0x11225C, 1).CGColor,
               (__bridge id)digsColor(0x050E24, 1).CGColor]
           : @[(__bridge id)digsColor(0x070B18, 1).CGColor,
               (__bridge id)digsColor(0x0B1024, 1).CGColor,
               (__bridge id)digsColor(0x04060D, 1).CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    bg.name = @"ionBg";
    [track addSublayer:bg];

    CALayer *vortex = [CALayer layer];
    vortex.name = @"ionVortex";
    [track addSublayer:vortex];
    NSArray *colors = on ? @[digsColor(0x69F4FF, 0.92), digsColor(0x8E7BFF, 0.82), digsColor(0x47C8FF, 0.72)]
                         : @[digsColor(0x5980C4, 0.55), digsColor(0x6A5BB0, 0.55), digsColor(0x4366A8, 0.5)];
    for (int i = 0; i < 3; i++) {
        CALayer *holder = [CALayer layer];
        holder.name = [NSString stringWithFormat:@"ionRing%d", i];
        CAShapeLayer *arc = [CAShapeLayer layer];
        arc.name = @"ionArc";
        arc.fillColor = [UIColor clearColor].CGColor;
        arc.strokeColor = ((UIColor *)colors[i]).CGColor;
        arc.lineCap = kCALineCapRound;
        [holder addSublayer:arc];
        [vortex addSublayer:holder];
        digsSpin(holder, @"digs_vortex_spin", on ? (2.6 + i * 0.9) : (4.6 + i * 1.2), i % 2 == 1);
    }

    CAShapeLayer *core = [CAShapeLayer layer];
    core.name = @"ionCore";
    core.fillColor = (on ? digsColor(0xD9FFFF, 0.95) : digsColor(0x88A8E8, 0.55)).CGColor;
    core.shadowColor = (on ? digsColor(0x62EFFF, 1) : digsColor(0x5A7CE0, 1)).CGColor;
    core.shadowOpacity = on ? 0.95f : 0.5f;
    core.shadowOffset = CGSizeZero;
    [track addSublayer:core];
    digsPulse(core, @"digs_ion_core_pulse", 0.78, 1.16, on ? 1.15 : 2.1, @"transform.scale");
    digsPulse(core, @"digs_ion_core_glow", 0.55, 0.95, on ? 1.5 : 2.4, @"opacity");

    CALayer *spinners = [CALayer layer];
    spinners.name = @"ionParticles";
    [track addSublayer:spinners];
    for (int i = 0; i < 6; i++) {
        CAShapeLayer *dot = digsCircle(CGRectZero, (UIColor *)colors[i % 3]);
        dot.name = @"ionDot";
        [spinners addSublayer:dot];
    }
    digsSpin(spinners, @"digs_ion_particles_spin", on ? 3.6 : 5.8, NO);
}

- (CALayer *)buildOrb:(BOOL)on {
    CALayer *art = [CALayer layer];
    art.name = on ? @"orbOn" : @"orbOff";

    CAGradientLayer *glow = digsRadialGradient(CGRectZero,
        @[(__bridge id)(on ? digsColor(0x66EEFF, 0.55) : digsColor(0x5E7CD8, 0.30)).CGColor,
          (__bridge id)(on ? digsColor(0x7A6BFF, 0.22) : digsColor(0x4B4A9B, 0.10)).CGColor,
          (__bridge id)[UIColor clearColor].CGColor],
        @[@0.0, @0.55, @1.0], CGPointMake(0.5, 0.5), CGPointMake(1.0, 1.0));
    glow.name = @"orbGlow";
    [art addSublayer:glow];
    digsPulse(glow, @"digs_orb_glow_pulse", 0.86, 1.12, on ? 1.4 : 2.3, @"transform.scale");

    CAGradientLayer *body = digsRadialGradient(CGRectZero,
        on ? @[(__bridge id)digsColor(0xF4FFFF, 1).CGColor,
               (__bridge id)digsColor(0x62ECFF, 1).CGColor,
               (__bridge id)digsColor(0x2F6DFF, 1).CGColor,
               (__bridge id)digsColor(0x141A5E, 1).CGColor]
           : @[(__bridge id)digsColor(0xB9D0FF, 1).CGColor,
               (__bridge id)digsColor(0x5C8AE0, 1).CGColor,
               (__bridge id)digsColor(0x2E3B8C, 1).CGColor,
               (__bridge id)digsColor(0x11132E, 1).CGColor],
        @[@0.0, @0.32, @0.72, @1.0], CGPointMake(0.36, 0.30), CGPointMake(1.0, 1.0));
    body.name = @"orbBody";
    body.masksToBounds = YES;
    [art addSublayer:body];

    CAShapeLayer *spec = digsCircle(CGRectZero, [UIColor colorWithWhite:1 alpha:(on ? 0.62 : 0.30)]);
    spec.name = @"orbSpec";
    [art addSublayer:spec];

    for (int i = 0; i < 2; i++) {
        CALayer *holder = [CALayer layer];
        holder.name = [NSString stringWithFormat:@"orbRing%d", i];
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.name = @"orbRingPath";
        ring.fillColor = [UIColor clearColor].CGColor;
        ring.strokeColor = (i == 0
            ? (on ? digsColor(0x7DF6FF, 0.95) : digsColor(0x6E8FD8, 0.65))
            : (on ? digsColor(0xB28CFF, 0.92) : digsColor(0x7A6BC0, 0.60))).CGColor;
        ring.lineCap = kCALineCapRound;
        [holder addSublayer:ring];
        CAShapeLayer *dot = digsCircle(CGRectZero, (i == 0
            ? (on ? digsColor(0xC8FFFF, 1) : digsColor(0x9BB6EB, 0.8))
            : (on ? digsColor(0xD8C4FF, 1) : digsColor(0xA79AD8, 0.8))));
        dot.name = @"orbDot";
        [holder addSublayer:dot];
        [art addSublayer:holder];
        CGFloat tilt = (i == 0 ? 0.55 : -0.62);
        holder.transform = CATransform3DMakeRotation(tilt, 0, 0, 1);
        digsSpinFrom(holder, @"digs_orb_ring_spin", on ? (2.2 + i * 1.1) : (3.8 + i * 1.4), i == 1, tilt);
    }

    digsPulse(body, @"digs_orb_body_pulse", 0.965, 1.035, on ? 1.25 : 2.0, @"transform.scale");
    return art;
}

- (void)layoutArt {
    CGFloat w = self.boundsSize.width, h = self.boundsSize.height, d = self.thumbD;
    for (CALayer *track in @[self.onTrack, self.offTrack]) {
        for (CALayer *l in track.sublayers) {
            if ([l.name isEqualToString:@"ionBg"]) {
                l.frame = CGRectMake(0, 0, w, h);
            } else if ([l.name isEqualToString:@"ionVortex"]) {
                l.frame = CGRectMake(0, 0, w, h);
                NSUInteger idx = 0;
                for (CALayer *holder in l.sublayers) {
                    if ([holder.name hasPrefix:@"ionRing"]) {
                        holder.bounds = CGRectMake(0, 0, w, h);
                        holder.position = CGPointMake(w * 0.5, h * 0.5);
                        CGFloat rd = h * (0.42 + idx * 0.17);
                        CGFloat lw = MAX(1.0, h * 0.06);
                        for (CALayer *sub in holder.sublayers) {
                            if (![sub isKindOfClass:[CAShapeLayer class]]) continue;
                            CAShapeLayer *arc = (CAShapeLayer *)sub;
                            arc.bounds = CGRectMake(0, 0, rd, rd);
                            arc.position = CGPointMake(w * 0.5, h * 0.5);
                            arc.lineWidth = lw;
                            arc.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(rd * 0.5, rd * 0.5)
                                                                       radius:(rd - lw) * 0.5
                                                                   startAngle:(CGFloat)(-0.4 + idx * 0.7)
                                                                     endAngle:(CGFloat)(1.55 + idx * 0.35)
                                                                    clockwise:YES].CGPath;
                        }
                        idx++;
                    }
                }
            } else if ([l.name isEqualToString:@"ionCore"]) {
                CAShapeLayer *core = (CAShapeLayer *)l;
                CGFloat cd = h * 0.24;
                core.bounds = CGRectMake(0, 0, cd, cd);
                core.position = CGPointMake(w * 0.5, h * 0.5);
                core.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, cd, cd)].CGPath;
                core.shadowRadius = h * 0.12;
            } else if ([l.name isEqualToString:@"ionParticles"]) {
                l.bounds = CGRectMake(0, 0, w, h);
                l.position = CGPointMake(w * 0.5, h * 0.5);
                NSUInteger di = 0;
                for (CALayer *sub in l.sublayers) {
                    if (![sub.name isEqualToString:@"ionDot"]) continue;
                    CGFloat ang = (CGFloat)di * 1.047 + 0.4;
                    CGFloat rad = h * (0.20 + 0.09 * (di % 3));
                    CGFloat dd = MAX(1.4, h * (di % 2 ? 0.045 : 0.065));
                    sub.bounds = CGRectMake(0, 0, dd, dd);
                    sub.position = CGPointMake(w * 0.5 + cos(ang) * rad * 1.45, h * 0.5 + sin(ang) * rad);
                    ((CAShapeLayer *)sub).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, dd, dd)].CGPath;
                    di++;
                }
            }
        }
    }
    [self layoutOrb:self.onThumb diameter:d];
    [self layoutOrb:self.offThumb diameter:d];
}

- (void)layoutOrb:(CALayer *)art diameter:(CGFloat)d {
    for (CALayer *l in art.sublayers) {
        if ([l.name isEqualToString:@"orbGlow"]) {
            l.bounds = CGRectMake(0, 0, d * 1.7, d * 1.7);
            l.position = CGPointMake(d * 0.5, d * 0.5);
        } else if ([l.name isEqualToString:@"orbBody"]) {
            l.frame = CGRectMake(0, 0, d, d);
            l.cornerRadius = d * 0.5;
        } else if ([l.name isEqualToString:@"orbSpec"]) {
            CGFloat sd = d * 0.28;
            l.bounds = CGRectMake(0, 0, sd, sd);
            l.position = CGPointMake(d * 0.36, d * 0.30);
            ((CAShapeLayer *)l).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, sd, sd)].CGPath;
        } else if ([l.name hasPrefix:@"orbRing"]) {
            BOOL second = [l.name isEqualToString:@"orbRing1"];
            CGFloat box = d * 1.42;
            CGFloat rw = d * (second ? 1.06 : 1.32);
            CGFloat rh = d * (second ? 0.34 : 0.46);
            l.bounds = CGRectMake(0, 0, box, box);
            l.position = CGPointMake(d * 0.5, d * 0.5);
            for (CALayer *sub in l.sublayers) {
                if ([sub.name isEqualToString:@"orbRingPath"] && [sub isKindOfClass:[CAShapeLayer class]]) {
                    CAShapeLayer *ring = (CAShapeLayer *)sub;
                    ring.frame = CGRectMake(0, 0, box, box);
                    ring.lineWidth = MAX(1.1, d * 0.05);
                    ring.path = digsEllipsePath(box * 0.5, box * 0.5, rw, rh);
                } else if ([sub.name isEqualToString:@"orbDot"]) {
                    CGFloat dd = MAX(1.4, d * 0.085);
                    sub.bounds = CGRectMake(0, 0, dd, dd);
                    sub.position = CGPointMake(box * 0.5 + rw * 0.5, box * 0.5);
                    ((CAShapeLayer *)sub).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, dd, dd)].CGPath;
                }
            }
        }
    }
}

- (void)applyThumbProgress:(CGFloat)progress {
    self.onThumb.opacity = (float)progress;
    self.offThumb.opacity = (float)(1.0 - progress);
}

- (void)updateStateAppearance:(BOOL)on {
    (void)on;
}
@end

#pragma mark - 款式三：双环轨道（Dual Ring Orbit）

@interface DIGSOrbitRenderer : DIGSStyleRenderer
@property (nonatomic, strong) CALayer *onThumb;
@property (nonatomic, strong) CALayer *offThumb;
@end

@implementation DIGSOrbitRenderer

- (void)buildArt {
    [self buildTrackArt:self.onTrack on:YES];
    [self buildTrackArt:self.offTrack on:NO];
    self.onThumb = [self buildPlanet:YES];
    self.offThumb = [self buildPlanet:NO];
    self.offThumb.opacity = 0.0f;
    [self.thumb addSublayer:self.offThumb];
    [self.thumb addSublayer:self.onThumb];
}

- (void)buildTrackArt:(CALayer *)track on:(BOOL)on {
    CAGradientLayer *bg = digsLinearGradient(CGRectMake(0, 0, 220, 100),
        on ? @[(__bridge id)digsColor(0x141D4A, 1).CGColor,
               (__bridge id)digsColor(0x1F2E66, 1).CGColor,
               (__bridge id)digsColor(0x090F26, 1).CGColor]
           : @[(__bridge id)digsColor(0x0A0F24, 1).CGColor,
               (__bridge id)digsColor(0x111A38, 1).CGColor,
               (__bridge id)digsColor(0x05070F, 1).CGColor],
        CGPointMake(0.5, 0.0), CGPointMake(0.5, 1.0));
    bg.name = @"orbitBg";
    [track addSublayer:bg];

    /* 星空微粒 */
    CALayer *stars = [CALayer layer];
    stars.name = @"orbitStars";
    [track addSublayer:stars];
    for (int i = 0; i < 10; i++) {
        CAShapeLayer *st = digsCircle(CGRectZero,
            [UIColor colorWithWhite:1 alpha:on ? 0.75 : 0.35]);
        st.name = @"orbitStar";
        [stars addSublayer:st];
        digsPulse(st, [NSString stringWithFormat:@"digs_star_%d", i],
                  on ? 0.35 : 0.20, on ? 1.0 : 0.6, 1.2 + (i % 4) * 0.45, @"opacity");
    }

    /* 两条轨道环 + 卫星 */
    for (int i = 0; i < 2; i++) {
        CALayer *holder = [CALayer layer];
        holder.name = (i == 0 ? @"orbitRingCyan" : @"orbitRingViolet");
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.name = @"orbitRingPath";
        ring.fillColor = [UIColor clearColor].CGColor;
        ring.strokeColor = (i == 0
            ? (on ? digsColor(0x62E8FF, 0.78) : digsColor(0x5A7BB8, 0.35))
            : (on ? digsColor(0xC88BFF, 0.74) : digsColor(0x7B63B8, 0.32))).CGColor;
        ring.lineWidth = 1.6;
        [holder addSublayer:ring];
        CAShapeLayer *sat = digsCircle(CGRectZero,
            (i == 0 ? (on ? digsColor(0xD6FBFF, 1) : digsColor(0x9FB6E0, 0.7))
                    : (on ? digsColor(0xF0DCFF, 1) : digsColor(0xB4A5D8, 0.7))));
        sat.name = @"orbitSat";
        [holder addSublayer:sat];
        [track addSublayer:holder];
        CGFloat tilt = (i == 0 ? 0.14 : -0.20);
        holder.transform = CATransform3DMakeRotation(tilt, 0, 0, 1);
        digsSpinFrom(holder, @"digs_orbit_spin", on ? (4.2 + i * 1.7) : (6.4 + i * 2.1), i == 1, tilt);
    }

    CAShapeLayer *core = [CAShapeLayer layer];
    core.name = @"orbitCore";
    core.fillColor = (on ? digsColor(0xE8F6FF, 0.95) : digsColor(0x9AA8D0, 0.5)).CGColor;
    core.shadowColor = (on ? digsColor(0x7CC8FF, 1) : digsColor(0x6E7FC8, 1)).CGColor;
    core.shadowOpacity = on ? 0.9f : 0.4f;
    core.shadowRadius = 10.0;
    core.shadowOffset = CGSizeZero;
    [track addSublayer:core];
    digsPulse(core, @"digs_orbit_core_pulse", 0.82, 1.14, on ? 1.4 : 2.3, @"transform.scale");
}

- (CALayer *)buildPlanet:(BOOL)on {
    CALayer *art = [CALayer layer];
    art.name = on ? @"planetOn" : @"planetOff";

    CAGradientLayer *glow = digsRadialGradient(CGRectZero,
        @[(__bridge id)(on ? digsColor(0x7FDBFF, 0.48) : digsColor(0x5D73C0, 0.25)).CGColor,
          (__bridge id)(on ? digsColor(0xB07DFF, 0.22) : digsColor(0x5B4DA0, 0.10)).CGColor,
          (__bridge id)[UIColor clearColor].CGColor],
        @[@0.0, @0.55, @1.0], CGPointMake(0.5, 0.5), CGPointMake(1.0, 1.0));
    glow.name = @"planetGlow";
    [art addSublayer:glow];
    digsPulse(glow, @"digs_planet_glow_pulse", 0.88, 1.1, on ? 1.5 : 2.4, @"transform.scale");

    CAGradientLayer *body = digsRadialGradient(CGRectZero,
        on ? @[(__bridge id)digsColor(0xC9DEFF, 1).CGColor,
               (__bridge id)digsColor(0x4059B8, 1).CGColor,
               (__bridge id)digsColor(0x172261, 1).CGColor,
               (__bridge id)digsColor(0x080B20, 1).CGColor]
           : @[(__bridge id)digsColor(0x9FB2DE, 1).CGColor,
               (__bridge id)digsColor(0x2E3E82, 1).CGColor,
               (__bridge id)digsColor(0x141A3F, 1).CGColor,
               (__bridge id)digsColor(0x070914, 1).CGColor],
        @[@0.0, @0.35, @0.75, @1.0], CGPointMake(0.36, 0.30), CGPointMake(1.0, 1.0));
    body.name = @"planetBody";
    body.masksToBounds = YES;
    [art addSublayer:body];

    for (int i = 0; i < 2; i++) {
        CALayer *holder = [CALayer layer];
        holder.name = (i == 0 ? @"planetRingCyan" : @"planetRingViolet");
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.name = @"planetRingPath";
        ring.fillColor = [UIColor clearColor].CGColor;
        ring.strokeColor = (i == 0
            ? (on ? digsColor(0x79EEFF, 0.95) : digsColor(0x6C89C2, 0.55))
            : (on ? digsColor(0xD29BFF, 0.92) : digsColor(0x8B78C4, 0.50))).CGColor;
        ring.lineWidth = 1.7;
        ring.lineCap = kCALineCapRound;
        [holder addSublayer:ring];
        CAShapeLayer *sat = digsCircle(CGRectZero, (i == 0
            ? digsColor(0xE0FBFF, 1) : digsColor(0xF4E6FF, 1)));
        sat.name = @"planetSat";
        [holder addSublayer:sat];
        [art addSublayer:holder];
        CGFloat tilt = (i == 0 ? 0.62 : -0.58);
        holder.transform = CATransform3DMakeRotation(tilt, 0, 0, 1);
        digsSpinFrom(holder, @"digs_planet_ring_spin", on ? (2.6 + i * 1.3) : (4.4 + i * 1.7), i == 1, tilt);
    }
    digsPulse(body, @"digs_planet_body_pulse", 0.97, 1.03, on ? 1.4 : 2.2, @"transform.scale");
    return art;
}

- (void)layoutArt {
    CGFloat w = self.boundsSize.width, h = self.boundsSize.height, d = self.thumbD;
    for (CALayer *track in @[self.onTrack, self.offTrack]) {
        for (CALayer *l in track.sublayers) {
            if ([l.name isEqualToString:@"orbitBg"]) {
                l.frame = CGRectMake(0, 0, w, h);
            } else if ([l.name isEqualToString:@"orbitStars"]) {
                l.frame = CGRectMake(0, 0, w, h);
                NSUInteger si = 0;
                for (CALayer *st in l.sublayers) {
                    if (![st.name isEqualToString:@"orbitStar"]) continue;
                    CGFloat sx = w * (0.06 + 0.088 * ((si * 7 + 3) % 11));
                    CGFloat sy = h * (0.14 + 0.24 * ((si * 5 + 1) % 4));
                    CGFloat sd = MAX(1.0, h * ((si % 3 == 0) ? 0.04 : 0.026));
                    st.bounds = CGRectMake(0, 0, sd, sd);
                    st.position = CGPointMake(sx, sy);
                    ((CAShapeLayer *)st).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, sd, sd)].CGPath;
                    si++;
                }
            } else if ([l.name isEqualToString:@"orbitRingCyan"] || [l.name isEqualToString:@"orbitRingViolet"]) {
                BOOL cyan = [l.name isEqualToString:@"orbitRingCyan"];
                CGFloat rw = w * (cyan ? 0.82 : 0.60);
                CGFloat rh = h * (cyan ? 0.62 : 0.42);
                l.bounds = CGRectMake(0, 0, rw, rh);
                l.position = CGPointMake(w * 0.5, h * 0.5);
                for (CALayer *sub in l.sublayers) {
                    if ([sub.name isEqualToString:@"orbitRingPath"] && [sub isKindOfClass:[CAShapeLayer class]]) {
                        CAShapeLayer *ring = (CAShapeLayer *)sub;
                        ring.frame = CGRectMake(0, 0, rw, rh);
                        ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0, 0, rw, rh), 1, 1)].CGPath;
                        ring.lineWidth = MAX(1.0, h * 0.028);
                    } else if ([sub.name isEqualToString:@"orbitSat"]) {
                        CGFloat sd = MAX(2.2, h * 0.09);
                        sub.bounds = CGRectMake(0, 0, sd, sd);
                        sub.position = CGPointMake(rw, rh * 0.5);
                        ((CAShapeLayer *)sub).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, sd, sd)].CGPath;
                    }
                }
            } else if ([l.name isEqualToString:@"orbitCore"]) {
                CAShapeLayer *core = (CAShapeLayer *)l;
                CGFloat cd = h * 0.20;
                core.bounds = CGRectMake(0, 0, cd, cd);
                core.position = CGPointMake(w * 0.5, h * 0.5);
                core.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, cd, cd)].CGPath;
                core.shadowRadius = h * 0.10;
            }
        }
    }
    [self layoutPlanet:self.onThumb diameter:d];
    [self layoutPlanet:self.offThumb diameter:d];
}

- (void)layoutPlanet:(CALayer *)art diameter:(CGFloat)d {
    for (CALayer *l in art.sublayers) {
        if ([l.name isEqualToString:@"planetGlow"]) {
            l.bounds = CGRectMake(0, 0, d * 1.7, d * 1.7);
            l.position = CGPointMake(d * 0.5, d * 0.5);
        } else if ([l.name isEqualToString:@"planetBody"]) {
            l.frame = CGRectMake(0, 0, d, d);
            l.cornerRadius = d * 0.5;
        } else if ([l.name isEqualToString:@"planetRingCyan"] || [l.name isEqualToString:@"planetRingViolet"]) {
            BOOL cyan = [l.name isEqualToString:@"planetRingCyan"];
            CGFloat box = d * 1.62;
            CGFloat rw = d * (cyan ? 1.36 : 1.12);
            CGFloat rh = d * (cyan ? 0.50 : 0.36);
            l.bounds = CGRectMake(0, 0, box, box);
            l.position = CGPointMake(d * 0.5, d * 0.5);
            for (CALayer *sub in l.sublayers) {
                if ([sub.name isEqualToString:@"planetRingPath"] && [sub isKindOfClass:[CAShapeLayer class]]) {
                    CAShapeLayer *ring = (CAShapeLayer *)sub;
                    ring.frame = CGRectMake(0, 0, box, box);
                    ring.path = digsEllipsePath(box * 0.5, box * 0.5, rw, rh);
                    ring.lineWidth = MAX(1.1, d * 0.05);
                } else if ([sub.name isEqualToString:@"planetSat"]) {
                    CGFloat sd = MAX(1.6, d * 0.095);
                    sub.bounds = CGRectMake(0, 0, sd, sd);
                    sub.position = CGPointMake(box * 0.5 + rw * 0.5, box * 0.5);
                    ((CAShapeLayer *)sub).path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, sd, sd)].CGPath;
                }
            }
        }
    }
}

- (void)applyThumbProgress:(CGFloat)progress {
    self.onThumb.opacity = (float)progress;
    self.offThumb.opacity = (float)(1.0 - progress);
}

- (void)updateStateAppearance:(BOOL)on {
    (void)on;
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
