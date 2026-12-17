// 漂流岛 DISwitchFX 3.2.39
//
// 全局开关「新款式」渲染层 —— 接入内嵌骚强动态开关引擎的 Scene 渲染层。
// 原版 SaoqiangSwitchArt*Scene 的
//   -updateInLayer:bounds:theme:on:rtl:enabled:scale:motion:rotate:transition:
// 被本文件接管；当 theme 等于本文件注册的款式索引时，用我们自己的可复用款式框架绘制，
// 其余主题照常交回原实现。系统开关与设置页卡片共用同一个渲染器，预览与实机一致。
//
// 可复用框架（以后加新款式只写一个 DIFXSlotStyle 子类并 register 即可）：
//   1) DIFXStyleRegistry：主题索引 -> 渲染器类；钩子收到 theme 时查表创建/复用渲染器。
//   2) DIFXSlotStyle：四素材槽基类（轨道关/轨道开/拇指关/拇指开）。
//      - 内置绘制：子类提供四个槽的程序化图像函数；
//      - 素材覆盖：引擎通过 -setCustomImages: 下发的 4 张图（可为 GIF）优先，
//        与骚强 0.1.3 源码 SaoqiangSwitchArtView 的素材优先级一致；
//      - 布局/进度/翻转动画/指纹旋转全部在基类完成，子类只关心画面。
//   3) DIFXDayNightStyle：款式「粒子昼夜开关」——
//      轨道关=深夜星点、轨道开=晨光浮尘、拇指关=像素弯月、拇指开=点阵太阳，
//      左下 L 形呼吸光弧 + 切换瞬间的粒子迸发（沿用 3.2.36 粒子昼夜设计）。
//
// 预览一致性：
//   设置页卡片（DISaoqiangThemePage）对本款式不再用原版预置 bundle 的绘图，
//   而是通过导出的 diFXCreatePreviewView / diFXPreviewSetOn 直接驱动同一个
//   DIFXSlotStyle 渲染器，因此卡片动画与系统开关显示完全一致。
//
// 素材语义（学自 0.1.3 源码）：
//   - 四个槽位固定顺序：trackOff, trackOn, knobOff, knobOn；
//   - 每个槽位独立：有自定义素材（PNG/JPEG/GIF）就显示素材，否则显示该槽内置画；
//   - GIF 用 UIImage.images 逐帧时长通过 CAKeyframeAnimation(contents) 逐帧播放；
//   - 开关状态只决定哪两个槽位可见（关：trackOff+knobOff；开：trackOn+knobOn）。
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <stdarg.h>
#import <unistd.h>
#import <string.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>

#define kDIFXThemeParticle 1L   /* 原「须佐与夜凯」索引，已从主题菜单删除，改为新款式「粒子昼夜开关」 */

/* ============================ 日志 ============================ */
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

#pragma mark - 基础绘制工具

static UIColor *diFXC(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static CAShapeLayer *diFXShape(CGPathRef path, UIColor *color, CALayer *parent) {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = path;
    layer.fillColor = color.CGColor;
    [parent addSublayer:layer];
    return layer;
}

static void diFXLoop(CALayer *layer, NSString *path, id from, id to,
                     CFTimeInterval duration, BOOL reverse, NSString *key) {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:path];
    animation.fromValue = from;
    animation.toValue = to;
    animation.duration = duration;
    animation.autoreverses = reverse;
    animation.repeatCount = HUGE_VALF;
    animation.removedOnCompletion = NO;
    [layer addAnimation:animation forKey:key];
}

/* ============================ 粒子昼夜：矢量图标 ============================ */

/* 点阵太阳：中心由小圆点聚成方阵 + 8 条点线射线 */
static UIBezierPath *diFXSunDottedPath(CGFloat d) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat g = d * 0.48;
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

/* ============================ 粒子昼夜：四槽内置画 ============================ */

/* 轨道画布 100x60：开=晨光暖白 + 浮尘，关=深夜蓝黑 + 星点 */
static CALayer *diFXDayNightTrackArt(BOOL on) {
    CALayer *canvas = [CALayer layer];
    canvas.bounds = CGRectMake(0, 0, 100, 60);

    CAGradientLayer *bg = [CAGradientLayer layer];
    bg.frame = canvas.bounds;
    bg.startPoint = CGPointMake(0.5, 0.0);
    bg.endPoint = CGPointMake(0.5, 1.0);
    bg.colors = on ? @[(__bridge id)diFXC(0.992, 0.988, 0.980, 1).CGColor,
                       (__bridge id)diFXC(0.905, 0.898, 0.882, 1).CGColor]
                   : @[(__bridge id)diFXC(0.115, 0.115, 0.135, 1).CGColor,
                       (__bridge id)diFXC(0.040, 0.040, 0.048, 1).CGColor];
    [canvas addSublayer:bg];

    if (on) {
        /* 白天：暖金色浮尘粒子缓慢上浮 + 呼吸 */
        for (NSUInteger i = 0; i < 14; i++) {
            CGFloat x = 6 + (CGFloat)((i * 37) % 88);
            CGFloat y = 8 + (CGFloat)((i * 23) % 44);
            CGFloat diameter = (i % 4 == 0) ? 1.8 : 1.1;
            CAShapeLayer *mote = diFXShape(
                [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, diameter, diameter)].CGPath,
                (i % 3 == 0) ? [UIColor colorWithWhite:1 alpha:1]
                             : diFXC(1.0, 0.80, 0.46, 1), canvas);
            mote.opacity = 0.25f;
            diFXLoop(mote, @"opacity", @(0.18 + (i % 3) * 0.10), @(0.72 + (i % 2) * 0.18),
                     1.3 + (i % 5) * 0.33, YES, @"fx_dust_glow");
            diFXLoop(mote, @"position", [NSValue valueWithCGPoint:mote.position],
                     [NSValue valueWithCGPoint:CGPointMake(mote.position.x + ((i % 2) ? 2.0 : -2.0),
                                                           y - 5.0)],
                     2.2 + (i % 4) * 0.45, YES, @"fx_dust_drift");
        }
    } else {
        /* 夜晚：冷色星点闪烁 */
        for (NSUInteger i = 0; i < 18; i++) {
            CGFloat x = 4 + (CGFloat)((i * 41) % 92);
            CGFloat y = 6 + (CGFloat)((i * 17) % 48);
            CGFloat diameter = (i % 3 == 0) ? 1.5 : 0.9;
            CAShapeLayer *star = diFXShape(
                [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, diameter, diameter)].CGPath,
                diFXC(0.82, 0.88, 1.0, 1), canvas);
            star.opacity = 0.35f;
            diFXLoop(star, @"opacity", @(0.25 + (i % 3) * 0.14), @(0.80 + (i % 4) * 0.05),
                     0.9 + (i % 5) * 0.27, YES, @"fx_star_twinkle");
        }
    }

    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = canvas.bounds;
    rim.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(canvas.bounds, 0.5, 0.5)
                                         cornerRadius:29.5].CGPath;
    rim.fillColor = [UIColor clearColor].CGColor;
    rim.strokeColor = on ? [UIColor colorWithWhite:1 alpha:0.85].CGColor
                         : [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    rim.lineWidth = 0.6;
    [canvas addSublayer:rim];
    return canvas;
}

/* 拇指画布 100x100（圆角方形）：开=白瓷 + 点阵太阳 + 橙色光弧，关=墨黑 + 像素弯月 + 蓝色光弧 */
static CALayer *diFXDayNightKnobArt(BOOL on) {
    CALayer *canvas = [CALayer layer];
    canvas.bounds = CGRectMake(0, 0, 100, 100);

    UIColor *accent = on ? diFXC(1.0, 0.66, 0.20, 1.0) : diFXC(0.46, 0.52, 1.0, 1.0);
    UIColor *accentBright = on ? diFXC(1.0, 0.80, 0.42, 1.0) : diFXC(0.72, 0.77, 1.0, 1.0);

    /* 左下 L 形呼吸光弧（路径沿用 3.2.36 粒子昼夜，100 坐标系） */
    UIBezierPath *arc = [UIBezierPath bezierPath];
    [arc moveToPoint:CGPointMake(-8.5, 48.0)];
    [arc addLineToPoint:CGPointMake(-8.5, 78.5)];
    [arc addArcWithCenter:CGPointMake(21.5, 78.5) radius:30.0
                startAngle:(CGFloat)M_PI endAngle:(CGFloat)M_PI / 2.0 clockwise:NO];
    [arc addLineToPoint:CGPointMake(52.0, 108.5)];

    CAShapeLayer *glowWide = [CAShapeLayer layer];
    glowWide.frame = canvas.bounds;
    glowWide.path = arc.CGPath;
    glowWide.fillColor = [UIColor clearColor].CGColor;
    glowWide.strokeColor = accent.CGColor;
    glowWide.lineCap = kCALineCapRound;
    glowWide.lineJoin = kCALineJoinRound;
    glowWide.lineWidth = 17.0;
    glowWide.shadowColor = accent.CGColor;
    glowWide.shadowOpacity = 0.95f;
    glowWide.shadowRadius = 22.0;
    glowWide.shadowOffset = CGSizeZero;
    glowWide.opacity = on ? 0.42f : 0.55f;
    [canvas addSublayer:glowWide];

    CAShapeLayer *glowCore = [CAShapeLayer layer];
    glowCore.frame = canvas.bounds;
    glowCore.path = arc.CGPath;
    glowCore.fillColor = [UIColor clearColor].CGColor;
    glowCore.strokeColor = accentBright.CGColor;
    glowCore.lineCap = kCALineCapRound;
    glowCore.lineJoin = kCALineJoinRound;
    glowCore.lineWidth = 4.5;
    glowCore.shadowColor = accentBright.CGColor;
    glowCore.shadowOpacity = 1.0f;
    glowCore.shadowRadius = 12.0;
    glowCore.shadowOffset = CGSizeZero;
    glowCore.opacity = on ? 0.95f : 1.0f;
    [canvas addSublayer:glowCore];
    diFXLoop(glowCore, @"opacity", @(0.62), @(1.0), 1.35, YES, @"fx_glow_breathe");

    /* 拇指主体渐变 + 圆角遮罩 */
    CAGradientLayer *thumbGrad = [CAGradientLayer layer];
    thumbGrad.frame = canvas.bounds;
    thumbGrad.cornerRadius = 30.0;
    thumbGrad.masksToBounds = YES;
    thumbGrad.startPoint = CGPointMake(0.25, 0.0);
    thumbGrad.endPoint = CGPointMake(0.75, 1.0);
    thumbGrad.colors = on ? @[(__bridge id)diFXC(1.0, 1.0, 1.0, 1).CGColor,
                              (__bridge id)diFXC(0.945, 0.940, 0.930, 1).CGColor]
                          : @[(__bridge id)diFXC(0.215, 0.215, 0.240, 1).CGColor,
                              (__bridge id)diFXC(0.105, 0.105, 0.120, 1).CGColor];
    [canvas addSublayer:thumbGrad];

    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = canvas.bounds;
    rim.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(canvas.bounds, 0.45, 0.45)
                                         cornerRadius:29.5].CGPath;
    rim.fillColor = [UIColor clearColor].CGColor;
    rim.strokeColor = on ? [UIColor colorWithRed:0.84 green:0.84 blue:0.86 alpha:0.85].CGColor
                         : [UIColor colorWithWhite:1 alpha:0.16].CGColor;
    rim.lineWidth = 0.8;
    [canvas addSublayer:rim];

    /* 顶部玻璃高光 */
    CAShapeLayer *sheen = [CAShapeLayer layer];
    sheen.frame = canvas.bounds;
    UIBezierPath *sheenPath = [UIBezierPath bezierPath];
    [sheenPath moveToPoint:CGPointMake(22.0, 8.5)];
    [sheenPath addQuadCurveToPoint:CGPointMake(78.0, 8.5) controlPoint:CGPointMake(50.0, 2.5)];
    sheen.path = sheenPath.CGPath;
    sheen.fillColor = [UIColor clearColor].CGColor;
    sheen.strokeColor = on ? [UIColor colorWithWhite:1 alpha:0.95].CGColor
                           : [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    sheen.lineCap = kCALineCapRound;
    sheen.lineWidth = 4.2;
    [canvas addSublayer:sheen];

    /* 图标 */
    if (on) {
        diFXShape(diFXSunDottedPath(100.0).CGPath, diFXC(0.20, 0.20, 0.23, 1.0), canvas);
    } else {
        CAShapeLayer *moon = diFXShape(diFXMoonPixelPath(100.0).CGPath,
                                       diFXC(0.98, 0.98, 0.99, 1.0), canvas);
        moon.shadowColor = diFXC(0.50, 0.56, 1.0, 0.9).CGColor;
        moon.shadowOpacity = 0.75f;
        moon.shadowRadius = 2.5;
        moon.shadowOffset = CGSizeZero;
    }
    return canvas;
}

/* GIF 逐帧时长：引擎解码素材时用同名 selector 作为关联键挂在 UIImage 上 */
static NSArray<NSNumber *> *diFXFrameDurations(UIImage *image) {
    static const void *key = NULL;
    if (!key) key = (const void *)sel_registerName("saoqiang_switchart_decodedFrameDurations");
    return objc_getAssociatedObject(image, key);
}

/* 自定义素材层：PNG/JPEG 静态图；GIF 逐帧离散 contents 动画（源自 0.1.3 源码） */
static CALayer *diFXImageLayer(UIImage *image) {
    CALayer *layer = [CALayer layer];
    layer.contentsGravity = kCAGravityResizeAspectFill;
    layer.contents = (__bridge id)(image.images.firstObject ?: image).CGImage;
    NSArray<UIImage *> *frames = image.images;
    NSArray<NSNumber *> *delays = diFXFrameDurations(image);
    if (frames.count > 1 && delays.count == frames.count) {
        NSMutableArray *values = [NSMutableArray arrayWithCapacity:frames.count + 1];
        NSMutableArray *times = [NSMutableArray arrayWithCapacity:frames.count + 1];
        NSTimeInterval elapsed = 0;
        for (NSUInteger i = 0; i < frames.count; i++) {
            [values addObject:(__bridge id)frames[i].CGImage];
            [times addObject:@(elapsed / image.duration)];
            elapsed += delays[i].doubleValue;
        }
        [values addObject:values.lastObject];
        [times addObject:@1];
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
        animation.values = values;
        animation.keyTimes = times;
        animation.calculationMode = kCAAnimationDiscrete;
        animation.duration = image.duration;
        animation.repeatCount = HUGE_VALF;
        animation.removedOnCompletion = NO;
        [layer addAnimation:animation forKey:@"fx_gif"];
    }
    return layer;
}

#pragma mark - 款式注册表

/* 渲染器基类：所有款式继承，updateAt... 由 Scene 钩子调用 */
@interface DIFXStyleRenderer : NSObject
@property (nonatomic, strong) CALayer *root;
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL hasState;
@property (nonatomic, assign) BOOL lastOn;
@property (nonatomic, assign) CGSize builtSize;
- (instancetype)initWithThemeIndex:(NSInteger)index;
- (void)updateWithBounds:(CGRect)bounds
                      on:(BOOL)on
                 enabled:(BOOL)enabled
                  motion:(BOOL)motion
                  rotate:(BOOL)rotate
              transition:(double)transition
            customImages:(NSArray *)images
         rotationSeconds:(double)rotationSeconds
               rtl:(BOOL)rtl;
- (void)setInteractiveProgress:(CGFloat)progress rtl:(BOOL)rtl;
- (void)previewSetOn:(BOOL)on animated:(BOOL)animated;
- (void)resizeToBounds:(CGRect)bounds;
- (void)remove;
@end

@implementation DIFXStyleRenderer
- (instancetype)initWithThemeIndex:(NSInteger)index {
    self = [super init];
    if (self) {
        _themeIndex = index;
        _root = [CALayer layer];
        _root.masksToBounds = NO;
        _root.backgroundColor = [UIColor clearColor].CGColor;
    }
    return self;
}
- (void)updateWithBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion
                  rotate:(BOOL)rotate transition:(double)transition customImages:(NSArray *)images
         rotationSeconds:(double)rotationSeconds rtl:(BOOL)rtl {
    (void)bounds; (void)on; (void)enabled; (void)motion; (void)rotate; (void)transition;
    (void)images; (void)rotationSeconds; (void)rtl;
}
- (void)setInteractiveProgress:(CGFloat)progress rtl:(BOOL)rtl { (void)progress; (void)rtl; }
- (void)previewSetOn:(BOOL)on animated:(BOOL)animated { (void)on; (void)animated; }
- (void)resizeToBounds:(CGRect)bounds { (void)bounds; }
- (void)remove {
    @try { [_root removeFromSuperlayer]; } @catch (NSException *e) { }
    for (CALayer *l in [_root.sublayers copy]) {
        @try { [l removeAllAnimations]; } @catch (NSException *e) { }
    }
}
@end

/* ============================ 四素材槽款式基类 ============================ */

/* 子类实现这四个方法返回各槽内置画（eye=YES 拇指 / NO 轨道，on 开/关）。
   默认实现返回 nil；基类对四个槽统一做「自定义素材优先，否则内置画」与全部布局动画。 */
@interface DIFXSlotStyle : DIFXStyleRenderer
@property (nonatomic, strong) CALayer *thumb;
@property (nonatomic, strong) CALayer *rotor;
@property (nonatomic, strong) NSArray<CALayer *> *hosts;
@property (nonatomic, strong) NSArray *slotImages;       /* 当前渲染的素材：NSNull 或 UIImage */
@property (nonatomic, strong) NSMutableArray *slotIsBuiltin; /* @(YES) 表示程序画 */
@property (nonatomic, assign) CGFloat progress;
@property (nonatomic, assign) BOOL geometryReady;
@property (nonatomic, assign) BOOL rtl;
@property (nonatomic, assign) double rotationSeconds;
@property (nonatomic, assign) BOOL rotateOn;
@property (nonatomic, assign) BOOL motionOn;
@property (nonatomic, assign) CGRect lastBounds;
@property (nonatomic, assign) BOOL lastEnabled;
@property (nonatomic, assign) BOOL lastRotate;
@property (nonatomic, assign) BOOL lastRtl;
@property (nonatomic, strong) NSArray *lastImages;
@property (nonatomic, assign) double lastRotationSeconds;
@property (nonatomic, assign) CFTimeInterval moveDuration;
- (CGFloat)hostCornerRadiusForSlot:(NSUInteger)slot size:(CGSize)size;
- (UIBezierPath *)thumbShadowPathForBounds:(CGRect)bounds;
- (void)didChangeOn:(BOOL)on;
- (void)previewSetOn:(BOOL)on animated:(BOOL)animated;
@end

@implementation DIFXSlotStyle

- (CALayer *)builtinArtForSlot:(NSUInteger)slot eye:(BOOL)eye on:(BOOL)on {
    (void)slot; (void)eye; (void)on;
    return nil;
}

- (instancetype)initWithThemeIndex:(NSInteger)index {
    self = [super initWithThemeIndex:index];
    if (!self) return nil;
    _thumb = [CALayer layer];
    _thumb.shadowColor = UIColor.blackColor.CGColor;
    _thumb.shadowOpacity = .16f;
    _thumb.shadowRadius = 1.0;
    _thumb.shadowOffset = CGSizeMake(0, 1);
    _rotor = [CALayer layer];
    [_thumb addSublayer:_rotor];

    NSMutableArray<CALayer *> *hosts = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < 4; i++) {
        CALayer *host = [CALayer layer];
        host.masksToBounds = NO;   /* 内置画可能带外发光, 由素材覆盖时再裁切 */
        host.opacity = i % 2 ? 0 : 1;
        if (i < 2) [self.root addSublayer:host];
        else [_rotor addSublayer:host];
        [hosts addObject:host];
    }
    [self.root addSublayer:_thumb];
    _hosts = [hosts copy];
    _progress = 0;
    _rotationSeconds = 2.4;
    _rotateOn = YES;
    _motionOn = YES;

    /* 初始四槽先铺内置画；引擎下发自定义素材后由 applySlotImages 替换 */
    NSMutableArray *isBuiltin = [NSMutableArray arrayWithCapacity:4];
    NSMutableArray *images = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < 4; i++) {
        CALayer *host = _hosts[i];
        CALayer *art = [self builtinArtForSlot:i eye:(i >= 2) on:(i % 2 != 0)];
        if (!art) art = i < 2 ? diFXDayNightTrackArt(i % 2 != 0) : diFXDayNightKnobArt(i % 2 != 0);
        [host addSublayer:art];
        [isBuiltin addObject:@YES];
        [images addObject:NSNull.null];
    }
    _slotIsBuiltin = isBuiltin;
    _slotImages = [images copy];
    return self;
}

- (void)applySlotImages:(NSArray *)rawImages {
    NSArray *images = nil;
    if ([rawImages isKindOfClass:[NSArray class]] && rawImages.count == 4) images = rawImages;
    else images = @[NSNull.null, NSNull.null, NSNull.null, NSNull.null];

    BOOL changed = !self.hasState;
    for (NSUInteger i = 0; i < 4; i++) {
        id want = images[i];
        if (![want isKindOfClass:[UIImage class]]) want = NSNull.null;
        id old = self.slotImages.count == 4 ? self.slotImages[i] : NSNull.null;
        if (old != want && ![old isEqual:want]) { changed = YES; break; }
    }
    if (!changed) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger i = 0; i < 4; i++) {
        id want = images[i];
        if (![want isKindOfClass:[UIImage class]]) want = NSNull.null;
        id old = self.slotImages.count == 4 ? self.slotImages[i] : NSNull.null;
        if (old == want || [old isEqual:want]) continue;
        CALayer *host = self.hosts[i];
        for (CALayer *sub in [host.sublayers copy]) [sub removeFromSuperlayer];
        BOOL builtin = (want == NSNull.null);
        CALayer *art = builtin ? [self builtinArtForSlot:i eye:(i >= 2) on:(i % 2 != 0)]
                               : diFXImageLayer((UIImage *)want);
        if (!art) art = builtin ? diFXDayNightKnobArt(i % 2 != 0) : diFXImageLayer((UIImage *)want);
        host.masksToBounds = (i < 2) ? YES : !builtin;
        [host addSublayer:art];
        self.slotIsBuiltin[i] = @(builtin);
    }
    self.slotImages = images;
    [CATransaction commit];
}

- (void)remove {
    [super remove];
    @try { [self.rotor removeAnimationForKey:@"fx_rotation"]; } @catch (NSException *e) { }
    @try { [self.thumb removeAnimationForKey:@"fx_move"]; } @catch (NSException *e) { }
    @try { [self.root removeAllAnimations]; } @catch (NSException *e) { }
}

- (void)layoutArtworkAnimated:(BOOL)allowAnim fromProgress:(CGFloat)oldProgress
                   oldThumb:(CGPoint)oldThumb oldOpacities:(NSArray<NSNumber *> *)oldOpacities {
    CGSize size = self.root.bounds.size;
    CGFloat width = MAX(0, size.width);
    CGFloat height = MAX(0, size.height);
    CGFloat height2 = MIN(height, width);   /* 轨道高度不超过宽度，防止极端尺寸 */
    CGRect track = CGRectMake(0, (height - height2) * .5, width, height2);
    /* 3.2.40: 内边距按真实开关 51x31 的比例(2/31)随高度缩放, 这样预览放大后
       拇指占比/行程与实机 51x31 完全一致(旧版固定 2pt 会让放大的预览拇指偏大)。 */
    CGFloat inset = MIN(height2 * (2.0 / 31.0), height2 * .1);
    CGFloat diameter = MAX(0, height2 - 2 * inset);
    CGFloat physical = self.rtl ? 1 - self.progress : self.progress;
    CGFloat travel = MAX(0, width - diameter - 2 * inset);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.thumb.bounds = CGRectMake(0, 0, diameter, diameter);
    CGPoint newThumb = CGPointMake(inset + diameter * .5 + travel * physical, CGRectGetMidY(track));
    self.thumb.position = newThumb;
    self.thumb.shadowPath = [self thumbShadowPathForBounds:self.thumb.bounds].CGPath;
    /* 3.2.40: 阴影随拇指尺寸等比缩放, 预览放大到 2.5x 时与真实 51x31 开关观感一致 */
    CGFloat shadowScale = MAX(0.0, diameter / 27.0);
    self.thumb.shadowRadius = 1.0 * shadowScale;
    self.thumb.shadowOffset = CGSizeMake(0, 1.0 * shadowScale);
    /* 旋转层不可用 frame，只用 bounds + position */
    self.rotor.bounds = self.thumb.bounds;
    self.rotor.position = CGPointMake(diameter * .5, diameter * .5);
    for (NSUInteger i = 0; i < 4; i++) {
        CALayer *host = self.hosts[i];
        host.bounds = CGRectMake(0, 0, (i < 2 ? track : self.thumb.bounds).size.width,
                                 (i < 2 ? track : self.thumb.bounds).size.height);
        host.position = i < 2 ? CGPointMake(CGRectGetMidX(track), CGRectGetMidY(track))
                              : CGPointMake(CGRectGetMidX(self.thumb.bounds), CGRectGetMidY(self.thumb.bounds));
        host.cornerRadius = [self hostCornerRadiusForSlot:i size:host.bounds.size];
        host.opacity = (float)(i % 2 ? self.progress : 1 - self.progress);
        BOOL builtin = self.slotIsBuiltin.count == 4 ? [self.slotIsBuiltin[i] boolValue] : YES;
        /* 3.2.40: 轨道槽必须按 host.cornerRadius 裁切(否则内置渐变是直角矩形);
           拇指槽内置画保留 masksToBounds=NO 以露出 L 形外发光。 */
        host.masksToBounds = (i < 2) ? YES : !builtin;
        CALayer *art = host.sublayers.firstObject;
        if (!art) continue;
        if (builtin) {
            CGFloat canonicalHeight = i < 2 ? 60 : 100;
            art.anchorPoint = CGPointMake(0.5, 0.5);
            art.bounds = CGRectMake(0, 0, 100, canonicalHeight);
            art.position = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
            art.transform = CATransform3DMakeScale(CGRectGetWidth(host.bounds) / 100,
                                                    CGRectGetHeight(host.bounds) / canonicalHeight, 1);
        } else {
            art.transform = CATransform3DIdentity;
            art.frame = host.bounds;
        }
    }
    [CATransaction commit];

    if (allowAnim && self.motionOn) {
        CFTimeInterval dur = self.moveDuration > 0.001 ? self.moveDuration : 0.22;
        if (oldThumb.x != 0 || oldThumb.y != 0) {
            CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"position"];
            move.fromValue = [NSValue valueWithCGPoint:oldThumb];
            move.toValue = [NSValue valueWithCGPoint:newThumb];
            move.duration = MAX(0.34, dur);
            move.damping = 15.0;
            move.stiffness = 220.0;
            move.mass = 1.0;
            move.initialVelocity = 0.0;
            [self.thumb addAnimation:move forKey:@"fx_move"];
        }
        if (oldOpacities.count == 4) {
            for (NSUInteger i = 0; i < 4; i++) {
                CALayer *host = self.hosts[i];
                CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue = oldOpacities[i];
                fade.toValue = @(host.opacity);
                fade.duration = dur;
                fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                [host addAnimation:fade forKey:@"fx_state"];
            }
        }
    }
    (void)oldProgress;
}

- (void)syncRotation {
    NSString *key = @"fx_rotation";
    if (!self.rotateOn || !self.motionOn) {
        [self.rotor removeAnimationForKey:key];
        return;
    }
    double seconds = self.rotationSeconds;
    if (!isfinite(seconds) || seconds <= 0.05) seconds = 2.4;
    CAAnimation *existing = [self.rotor animationForKey:key];
    if (existing && fabs(existing.duration - seconds) < .001) return;
    double angle = 0;
    CALayer *presented = self.rotor.presentationLayer;
    if (presented) angle = atan2(presented.transform.m12, presented.transform.m11);
    diFXLoop(self.rotor, @"transform.rotation.z", @(angle), @(angle + M_PI * 2),
             seconds, NO, key);
}

- (CGFloat)hostCornerRadiusForSlot:(NSUInteger)slot size:(CGSize)size {
    (void)slot;
    return MIN(size.width, size.height) * .5;
}

- (UIBezierPath *)thumbShadowPathForBounds:(CGRect)bounds {
    return [UIBezierPath bezierPathWithOvalInRect:bounds];
}

- (void)didChangeOn:(BOOL)on { (void)on; }

- (void)applyStateOn:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion rotate:(BOOL)rotate
          transition:(double)transition images:(NSArray *)images rotationSeconds:(double)rotationSeconds
                 rtl:(BOOL)rtl allowAnim:(BOOL)allowAnim bounds:(CGRect)bounds {
    self.rtl = rtl;
    self.motionOn = motion;
    self.rotateOn = rotate && motion;
    self.rotationSeconds = rotationSeconds > 0.05 ? rotationSeconds : 2.4;
    self.lastBounds = bounds;
    self.lastEnabled = enabled;
    self.lastRotate = rotate;
    self.lastRtl = rtl;
    self.lastImages = images;
    self.lastRotationSeconds = self.rotationSeconds;

    BOOL sizeChanged = !CGSizeEqualToSize(self.builtSize, bounds.size) || !self.geometryReady;
    if (sizeChanged) {
        self.root.bounds = CGRectMake(0, 0, bounds.size.width, bounds.size.height);
        self.root.position = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        self.builtSize = bounds.size;
        self.geometryReady = YES;
    }

    /* 素材：有自定义素材则覆盖对应槽；每次核对，素材变更时重建层 */
    NSArray *before = self.slotImages;
    [self applySlotImages:images];
    BOOL mediaChanged = (before != self.slotImages);

    CGFloat target = on ? 1 : 0;
    BOOL changed = self.hasState && (on != self.lastOn);
    CGPoint oldThumb = CGPointZero;
    NSMutableArray<NSNumber *> *oldOpacities = [NSMutableArray arrayWithCapacity:4];
    if (changed && !sizeChanged) {
        CALayer *presented = self.thumb.presentationLayer;
        oldThumb = presented ? presented.position : self.thumb.position;
        for (CALayer *host in self.hosts) {
            CALayer *ph = host.presentationLayer;
            [oldOpacities addObject:@(ph ? ph.opacity : host.opacity)];
        }
        /* 清除上次状态动画，避免叠加 */
        [self.thumb removeAnimationForKey:@"fx_move"];
        for (CALayer *host in self.hosts) [host removeAnimationForKey:@"fx_state"];
    } else {
        for (NSUInteger i = 0; i < 4; i++) [oldOpacities addObject:@0];
    }

    self.progress = target;
    BOOL animate = changed && !sizeChanged && motion && allowAnim && transition >= 0;
    CFTimeInterval dur = 0.22;
    if (transition > 0.001) dur = MIN(0.5, MAX(0.12, transition));
    self.moveDuration = dur;
    [self layoutArtworkAnimated:animate fromProgress:0 oldThumb:oldThumb oldOpacities:oldOpacities];
    [self syncRotation];

    self.root.opacity = enabled ? 1.0f : 0.45f;
    self.lastOn = on;
    self.hasState = YES;
    if (animate) [self didChangeOn:on];
    (void)mediaChanged;
}

- (void)updateWithBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion
                  rotate:(BOOL)rotate transition:(double)transition customImages:(NSArray *)images
         rotationSeconds:(double)rotationSeconds rtl:(BOOL)rtl {
    [self applyStateOn:on enabled:enabled motion:motion rotate:rotate transition:transition
                images:images rotationSeconds:rotationSeconds rtl:rtl allowAnim:YES bounds:bounds];
}

- (void)previewSetOn:(BOOL)on animated:(BOOL)animated {
    CGRect bounds = self.lastBounds;
    if (CGRectIsEmpty(bounds)) return;
    if (!self.hasState) {
        [self applyStateOn:on enabled:YES motion:YES rotate:YES transition:0
                    images:self.lastImages rotationSeconds:2.4 rtl:NO allowAnim:NO bounds:bounds];
        return;
    }
    [self applyStateOn:on enabled:self.lastEnabled motion:YES rotate:YES
            transition:(animated ? 0.28 : 0.0) images:self.lastImages
      rotationSeconds:self.lastRotationSeconds rtl:self.lastRtl allowAnim:animated bounds:bounds];
}

- (void)resizeToBounds:(CGRect)bounds {
    if (CGRectIsEmpty(bounds)) return;
    BOOL on = self.hasState ? self.lastOn : YES;
    [self applyStateOn:on enabled:YES motion:YES rotate:YES transition:0
                images:self.lastImages rotationSeconds:self.lastRotationSeconds rtl:self.lastRtl
             allowAnim:NO bounds:bounds];
}

- (void)setInteractiveProgress:(CGFloat)progress rtl:(BOOL)rtl {
    if (!self.hasState) return;
    CGFloat p = isfinite(progress) ? MIN(1, MAX(0, progress)) : 0;
    self.progress = p;
    self.rtl = rtl;
    [self.thumb removeAnimationForKey:@"fx_move"];
    for (CALayer *host in self.hosts) [host removeAnimationForKey:@"fx_state"];
    [self layoutArtworkAnimated:NO fromProgress:p oldThumb:CGPointZero
                   oldOpacities:@[@0, @0, @0, @0]];
}
@end

/* ==================== 新款式「粒子昼夜开关」 ==================== */
@interface DIFXDayNightStyle : DIFXSlotStyle
@property (nonatomic, strong) CALayer *burstHost;
@end
@implementation DIFXDayNightStyle
- (instancetype)initWithThemeIndex:(NSInteger)index {
    self = [super initWithThemeIndex:index];
    if (self) {
        _burstHost = [CALayer layer];
        _burstHost.masksToBounds = NO;
        [self.root addSublayer:_burstHost];
    }
    return self;
}
- (CALayer *)builtinArtForSlot:(NSUInteger)slot eye:(BOOL)eye on:(BOOL)on {
    (void)eye;
    if (slot < 2) return diFXDayNightTrackArt(on);
    return diFXDayNightKnobArt(on);
}
- (CGFloat)hostCornerRadiusForSlot:(NSUInteger)slot size:(CGSize)size {
    if (slot >= 2) return MIN(size.width, size.height) * .30;
    return size.height * .5;
}
- (UIBezierPath *)thumbShadowPathForBounds:(CGRect)bounds {
    CGFloat cr = MIN(bounds.size.width, bounds.size.height) * .30;
    return [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:cr];
}
- (void)syncRotation {
    /* 粒子昼夜的圆角方形拇指不旋转, 只有内部呼吸光弧/星点/浮尘在动 */
    [self.rotor removeAnimationForKey:@"fx_rotation"];
}
- (void)didChangeOn:(BOOL)on {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self didChangeOn:on]; });
        return;
    }
    if (!self.burstHost) return;
    CGSize size = self.root.bounds.size;
    CGFloat w = size.width, h = size.height;
    if (w < 14 || h < 10) return;
    self.burstHost.frame = self.root.bounds;
    CGFloat height2 = MIN(h, w);
    CGFloat inset = MIN(2.0, height2 * .1);
    CGFloat d = MAX(0, height2 - 2 * inset);
    CGFloat physical = self.rtl ? 1 - self.progress : self.progress;
    CGFloat travel = MAX(0, w - d - 2 * inset);
    CGPoint c = CGPointMake(inset + d * .5 + travel * physical, h * .5);
    UIColor *accent = on ? diFXC(1.0, 0.70, 0.28, 1) : diFXC(0.58, 0.64, 1.0, 1);
    for (NSInteger i = 0; i < 16; i++) {
        CAShapeLayer *dot = [CAShapeLayer layer];
        CGFloat sz = MAX(1.8, d * ((i % 3 == 0) ? 0.075 : 0.05));
        dot.bounds = CGRectMake(0, 0, sz, sz);
        dot.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz, sz)
                                              cornerRadius:sz * .3].CGPath;
        dot.position = c;
        dot.fillColor = ((i % 4) == 0 ? [UIColor whiteColor] : accent).CGColor;
        dot.opacity = 0.0f;
        [self.burstHost addSublayer:dot];
        CGFloat ang = ((CGFloat)i / 16.0) * (CGFloat)M_PI * 2.0 + (CGFloat)(i % 3) * 0.22;
        CGFloat dist = d * (0.46 + (CGFloat)(i % 4) * 0.13);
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
        grp.duration = 0.45 + (double)(i % 3) * 0.07;
        grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        grp.fillMode = kCAFillModeForwards;
        grp.removedOnCompletion = YES;
        dot.opacity = 1.0f;
        [dot addAnimation:grp forKey:@"fxBurst"];
        __weak CAShapeLayer *wd = dot;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [wd removeFromSuperlayer]; });
    }
}
@end

#pragma mark - 款式注册与挂载

static NSMutableDictionary<NSNumber *, Class> *gDIFXStyleClasses;
static NSMutableArray<NSNumber *> *gDIFXStyleIndexes;

static void diFXRegisterStyleClass(NSInteger themeIndex, Class cls) {
    if (!cls) return;
    if (!gDIFXStyleClasses) {
        gDIFXStyleClasses = [NSMutableDictionary dictionary];
        gDIFXStyleIndexes = [NSMutableArray array];
    }
    if (!gDIFXStyleClasses[@(themeIndex)]) [gDIFXStyleIndexes addObject:@(themeIndex)];
    gDIFXStyleClasses[@(themeIndex)] = cls;
}

/* 注册表初始化：以后加新款式只需在此加一行 + 写子类 */
static void diFXEnsureRegistry(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        diFXRegisterStyleClass(kDIFXThemeParticle, [DIFXDayNightStyle class]);
    });
}

static Class diFXStyleClassForTheme(NSInteger theme) {
    diFXEnsureRegistry();
    return gDIFXStyleClasses[@(theme)];
}

#pragma mark - 设置页卡片预览视图（与系统开关共用同一渲染器）

/* 3.2.40: 预览严格按真实系统开关 UISwitch 的 51:31 比例渲染(与实机同一套几何公式:
   内边距/拇指直径/行程/圆角/阴影都随高度等比), 卡片里只做等比铺放, 不做拉伸变形,
   所以预览与真实应用逐项同构。 */
static const CGFloat kDIFXRealSwitchAspect = 51.0 / 31.0;

@interface DIFXPreviewView : UIView
@property (nonatomic, strong) DIFXStyleRenderer *renderer;
@property (nonatomic, assign) BOOL previewOn;
@property (nonatomic, assign) CGSize appliedSize;
- (instancetype)initWithFrame:(CGRect)frame theme:(long)theme;
- (void)setPreviewOn:(BOOL)on animated:(BOOL)animated;
@end

@implementation DIFXPreviewView

- (instancetype)initWithFrame:(CGRect)frame theme:(long)theme {
    Class cls = diFXStyleClassForTheme(theme);
    if (!cls) return nil;
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.userInteractionEnabled = NO;
    self.previewOn = YES;
    self.renderer = [[cls alloc] initWithThemeIndex:(NSInteger)theme];
    [self.layer addSublayer:self.renderer.root];
    [self di_syncRenderer];
    return self;
}

- (CGRect)di_fitRect {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    if (w < 1.0 || h < 1.0) return CGRectZero;
    CGFloat aw = w, ah = w / kDIFXRealSwitchAspect;
    if (ah > h) { ah = h; aw = h * kDIFXRealSwitchAspect; }
    return CGRectMake((w - aw) / 2.0, (h - ah) / 2.0, aw, ah);
}

- (void)di_syncRenderer {
    CGRect rect = [self di_fitRect];
    if (CGRectIsEmpty(rect)) return;
    CGSize sz = rect.size;
    if (self.renderer.hasState &&
        fabs(sz.width - self.appliedSize.width) < 0.01 &&
        fabs(sz.height - self.appliedSize.height) < 0.01) {
        return;
    }
    self.appliedSize = sz;
    if (!self.renderer.hasState) {
        [self.renderer updateWithBounds:rect on:YES enabled:YES motion:YES rotate:YES
                             transition:0.0 customImages:nil rotationSeconds:2.4 rtl:NO];
    } else {
        [self.renderer resizeToBounds:rect];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self di_syncRenderer];
}

- (void)setPreviewOn:(BOOL)on animated:(BOOL)animated {
    self.previewOn = on;
    [self.renderer previewSetOn:on animated:animated];
}
@end

__attribute__((visibility("default")))
UIView *diFXCreatePreviewView(CGRect frame, long theme) {
    diFXEnsureRegistry();
    return [[DIFXPreviewView alloc] initWithFrame:frame theme:theme];
}

__attribute__((visibility("default")))
void diFXPreviewSetOn(UIView *view, BOOL on, BOOL animated) {
    if (![view isKindOfClass:[DIFXPreviewView class]]) return;
    @try { [(DIFXPreviewView *)view setPreviewOn:on animated:animated]; } @catch (NSException *e) { }
}


static char kDIFXRendererKey;
static char kDIFXSceneImagesKey;

static DIFXStyleRenderer *diFXRendererForLayer(CALayer *layer) {
    return objc_getAssociatedObject(layer, &kDIFXRendererKey);
}

static void diFXSceneRemove(CALayer *layer) {
    if (!layer) return;
    DIFXStyleRenderer *r = diFXRendererForLayer(layer);
    if (!r) return;
    @try { [r remove]; } @catch (NSException *e) { }
    objc_setAssociatedObject(layer, &kDIFXRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void diFXSceneApply(id scene, CALayer *layer, long theme, CGRect bounds, BOOL on,
                           BOOL rtl, BOOL enabled, BOOL motion, BOOL rotate, double transition) {
    if (!layer) return;
    Class styleCls = diFXStyleClassForTheme(theme);
    if (!styleCls) {
        diFXSceneRemove(layer);
        if (scene) objc_setAssociatedObject(scene, &kDIFXRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    DIFXStyleRenderer *renderer = diFXRendererForLayer(layer);
    if (!renderer || ![renderer isKindOfClass:styleCls]) {
        if (renderer) { @try { [renderer remove]; } @catch (NSException *e) { } }
        renderer = [[styleCls alloc] initWithThemeIndex:(NSInteger)theme];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        renderer.root.frame = bounds;
        objc_setAssociatedObject(layer, &kDIFXRendererKey, renderer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [layer addSublayer:renderer.root];
        [CATransaction commit];
    }
    if (layer.sublayers.lastObject != renderer.root) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer addSublayer:renderer.root];
        [CATransaction commit];
    }
    if (scene) objc_setAssociatedObject(scene, &kDIFXRendererKey, renderer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSArray *images = scene ? objc_getAssociatedObject(scene, &kDIFXSceneImagesKey) : nil;
    double rotationSeconds = 2.4;
    if (scene && [scene respondsToSelector:NSSelectorFromString(@"rotationSeconds")]) {
        @try {
            rotationSeconds = ((double (*)(id, SEL))objc_msgSend)(scene,
                NSSelectorFromString(@"rotationSeconds"));
        } @catch (NSException *e) { rotationSeconds = 2.4; }
    }
    double delay = transition;
    if (!(delay >= 0) || !isfinite(delay)) delay = 0.0;
    [renderer updateWithBounds:bounds on:on enabled:enabled motion:motion rotate:rotate
                    transition:delay customImages:images rotationSeconds:rotationSeconds rtl:rtl];
}

#pragma mark - Scene 方法 Hook

typedef void (*diFXSceneUpdateFn)(id, SEL, CALayer *, CGRect, long, BOOL, BOOL, BOOL, double, BOOL, BOOL, double);

static SEL diFXUpdateSel, diFXCustomSel, diFXProgressSel;
static CFMutableDictionaryRef gDIFXOrigUpdateIMPs;   /* Class* -> IMP */
static CFMutableDictionaryRef gDIFXOrigCustomIMPs;   /* Class* -> IMP */
static CFMutableDictionaryRef gDIFXOrigProgressIMPs; /* Class* -> IMP */
static NSMutableSet<NSString *> *gDIFXLogged;

static IMP diFXOrigIMPForClass(Class cls, CFMutableDictionaryRef dict) {
    if (!dict || !cls) return NULL;
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        intptr_t v = 0;
        if (CFDictionaryGetValueIfPresent(dict, (__bridge const void *)c, (const void **)&v)) {
            return (IMP)v;
        }
    }
    return NULL;
}

static void diFXSceneUpdateHook(id self, SEL _cmd, CALayer *layer, CGRect bounds, long theme,
                                BOOL on, BOOL rtl, BOOL enabled, double scale,
                                BOOL motion, BOOL rotate, double transition) {
    if (diFXStyleClassForTheme(theme)) {
        @try {
            diFXSceneApply(self, layer, theme, bounds, on, rtl, enabled, motion, rotate, transition);
        } @catch (NSException *e) {
            diFXLog(@"apply exception %@: %@", e.name, e.reason);
        }
        return;
    }
    @try { diFXSceneRemove(layer); } @catch (NSException *e) { }
    if (self) objc_setAssociatedObject(self, &kDIFXRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigUpdateIMPs);
    if (orig) {
        ((diFXSceneUpdateFn)orig)(self, _cmd, layer, bounds, theme, on, rtl, enabled, scale,
                                  motion, rotate, transition);
    }
}

static void diFXSetCustomImagesHook(id self, SEL _cmd, id images) {
    objc_setAssociatedObject(self, &kDIFXSceneImagesKey, images, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigCustomIMPs);
    if (orig) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, images);
    }
}

static void diFXSetProgressHook(id self, SEL _cmd, double progress) {
    DIFXStyleRenderer *renderer = self ? objc_getAssociatedObject(self, &kDIFXRendererKey) : nil;
    if (renderer && [renderer isKindOfClass:[DIFXSlotStyle class]]) {
        @try {
            [(DIFXSlotStyle *)renderer setInteractiveProgress:(CGFloat)progress rtl:NO];
        } @catch (NSException *e) { }
        return;
    }
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigProgressIMPs);
    if (orig) {
        ((void (*)(id, SEL, double))orig)(self, _cmd, progress);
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

static void diFXHookClassMethod(Class c, SEL sel, IMP hook,
                                CFMutableDictionaryRef dict, int *changed,
                                const char *label) {
    if (!c || !sel) return;
    @try {
        Method m = diFXOwnMethod(c, sel);
        if (!m) return;
        IMP cur = method_getImplementation(m);
        if (cur == hook) return;
        intptr_t old = (intptr_t)cur;
        CFDictionarySetValue(dict, (__bridge const void *)c, (const void *)old);
        method_setImplementation(m, hook);
        if (changed) (*changed)++;
        const char *name = class_getName(c);
        NSString *key = [NSString stringWithFormat:@"%p:%s:%s", c, name ? name : "?", label];
        if (gDIFXLogged && ![gDIFXLogged containsObject:key]) {
            [gDIFXLogged addObject:key];
            diFXLog(@"hooked %s %s @ %p", name ? name : "?", label, c);
        }
    } @catch (NSException *e) { }
}

static void diFXHookClass(Class c, int *changed) {
    diFXHookClassMethod(c, diFXUpdateSel, (IMP)diFXSceneUpdateHook,
                        gDIFXOrigUpdateIMPs, changed, "update");
    diFXHookClassMethod(c, diFXCustomSel, (IMP)diFXSetCustomImagesHook,
                        gDIFXOrigCustomIMPs, changed, "customImages");
    diFXHookClassMethod(c, diFXProgressSel, (IMP)diFXSetProgressHook,
                        gDIFXOrigProgressIMPs, changed, "progress");
}

__attribute__((visibility("default")))
void diFXInstallSceneHooks(void) {
    diFXEnsureRegistry();
    if (!diFXUpdateSel) diFXUpdateSel = NSSelectorFromString(@"updateInLayer:bounds:theme:on:rtl:enabled:scale:motion:rotate:transition:");
    if (!diFXCustomSel) diFXCustomSel = NSSelectorFromString(@"setCustomImages:");
    if (!diFXProgressSel) diFXProgressSel = NSSelectorFromString(@"setInteractiveProgress:");
    if (!gDIFXOrigUpdateIMPs) {
        gDIFXOrigUpdateIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigCustomIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigProgressIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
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
                diFXHookClass(c, &changed);
            }
            free(classes);
        }
    }
    /* 2) 直接遍历已加载 image 取各自类符号，防止重名类只注册一个对象时漏掉副本 */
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
            if (c) diFXHookClass(c, &changed);
        }
    }
    if (changed > 0) diFXLog(@"install done changed=%d", changed);
}

#pragma mark - 初始化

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
