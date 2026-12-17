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

/* ============================ 粒子昼夜：矢量图标（按视频效果） ============================ */

/* 云朵路径：多个圆叠成的蓬松云 */
static void diFXAppendPuff(UIBezierPath *path, CGFloat cx, CGFloat cy, CGFloat r) {
    [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - r, cy - r, r * 2, r * 2)]];
}

/* 轨道画布 100x60：开=晨光暖白 + 橙色描边，关=深夜蓝黑 + 淡边，星河流淌微粒 */
static CALayer *diFXDayNightTrackArt(BOOL on) {
    CALayer *canvas = [CALayer layer];
    canvas.bounds = CGRectMake(0, 0, 100, 60);

    CAGradientLayer *bg = [CAGradientLayer layer];
    bg.frame = canvas.bounds;
    bg.cornerRadius = 30.0;
    bg.masksToBounds = YES;
    bg.startPoint = CGPointMake(0.5, 0.0);
    bg.endPoint = CGPointMake(0.5, 1.0);
    bg.colors = on ? @[(__bridge id)diFXC(0.992, 0.988, 0.998, 1).CGColor,
                       (__bridge id)diFXC(0.922, 0.914, 0.958, 1).CGColor]
                   : @[(__bridge id)diFXC(0.125, 0.125, 0.158, 1).CGColor,
                       (__bridge id)diFXC(0.032, 0.032, 0.048, 1).CGColor];
    [canvas addSublayer:bg];

    /* 顶部柔光 */
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.frame = CGRectMake(3, 1.5, 94, 24);
    sheen.cornerRadius = 12;
    sheen.startPoint = CGPointMake(0.5, 0.0);
    sheen.endPoint = CGPointMake(0.5, 1.0);
    sheen.colors = @[(__bridge id)[UIColor colorWithWhite:1 alpha:on ? 0.60 : 0.10].CGColor,
                     (__bridge id)[UIColor colorWithWhite:1 alpha:0.0].CGColor];
    [canvas addSublayer:sheen];

    /* 星河流淌微粒：缓慢漂浮 + 呼吸闪烁 */
    for (NSUInteger i = 0; i < 10; i++) {
        CGFloat x = 6 + (CGFloat)((i * 37 + 11) % 88);
        CGFloat y = 8 + (CGFloat)((i * 23 + 5) % 44);
        CGFloat d = (i % 4 == 0) ? 1.5 : 0.9;
        CAShapeLayer *mote = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, d, d)].CGPath,
            (on ? diFXC(1.0, 0.86, 0.56, 1) : diFXC(0.78, 0.86, 1.0, 1)), canvas);
        mote.opacity = 0.30f;
        diFXLoop(mote, @"opacity", @(0.16 + (i % 3) * 0.08), @(0.55 + (i % 2) * 0.18),
                 1.4 + (i % 5) * 0.37, YES, @"fx_dust_glow");
        diFXLoop(mote, @"position", [NSValue valueWithCGPoint:mote.position],
                 [NSValue valueWithCGPoint:CGPointMake(mote.position.x + ((i % 2) ? 2.4 : -2.4),
                                                       y - 4.5)],
                 2.4 + (i % 4) * 0.5, YES, @"fx_dust_drift");
    }

    /* 外框描边：开=橙色发光边，关=淡冷光边 */
    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = canvas.bounds;
    rim.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(canvas.bounds, 1.0, 1.0)
                                         cornerRadius:29.0].CGPath;
    rim.fillColor = [UIColor clearColor].CGColor;
    rim.strokeColor = on ? diFXC(0.965, 0.720, 0.420, 0.95).CGColor
                         : [UIColor colorWithWhite:1 alpha:0.13].CGColor;
    rim.lineWidth = on ? 1.5 : 0.9;
    [canvas addSublayer:rim];

    CAShapeLayer *inner = [CAShapeLayer layer];
    inner.frame = canvas.bounds;
    inner.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(canvas.bounds, 2.6, 2.6)
                                          cornerRadius:27.4].CGPath;
    inner.fillColor = [UIColor clearColor].CGColor;
    inner.strokeColor = on ? [UIColor colorWithWhite:1 alpha:0.72].CGColor
                           : [UIColor colorWithWhite:1 alpha:0.055].CGColor;
    inner.lineWidth = 0.8;
    [canvas addSublayer:inner];
    return canvas;
}

/* 拇指画布 100x100（透明底）：开=灰色太阳符号，关=白色弯月+星点 */
static CALayer *diFXDayNightKnobArt(BOOL on) {
    CALayer *canvas = [CALayer layer];
    canvas.bounds = CGRectMake(0, 0, 100, 100);

    if (on) {
        UIColor *gray = diFXC(0.43, 0.45, 0.48, 1.0);
        CAShapeLayer *disc = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(27.0, 27.0, 46.0, 46.0)].CGPath,
            gray, canvas);
        disc.name = @"fx_sun_disc";
        UIBezierPath *rays = [UIBezierPath bezierPath];
        for (int k = 0; k < 8; k++) {
            CGFloat ang = (CGFloat)k * (CGFloat)M_PI / 4.0;
            CGFloat ca = cos(ang), sa = sin(ang);
            [rays moveToPoint:CGPointMake(50.0 + ca * 32.0, 50.0 + sa * 32.0)];
            [rays addLineToPoint:CGPointMake(50.0 + ca * 45.0, 50.0 + sa * 45.0)];
        }
        CAShapeLayer *ray = [CAShapeLayer layer];
        ray.frame = canvas.bounds;
        ray.path = rays.CGPath;
        ray.fillColor = [UIColor clearColor].CGColor;
        ray.strokeColor = gray.CGColor;
        ray.lineWidth = 8.0;
        ray.lineCap = kCALineCapRound;
        [canvas addSublayer:ray];
    } else {
        UIBezierPath *moon = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(20.0, 26.0, 56.0, 56.0)];
        [moon appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(36.0, 18.0, 44.0, 44.0)]];
        moon.usesEvenOddFillRule = YES;
        CAShapeLayer *ml = diFXShape(moon.CGPath, diFXC(0.985, 0.985, 0.995, 1.0), canvas);
        ml.fillRule = kCAFillRuleEvenOdd;
        ml.shadowColor = diFXC(0.55, 0.62, 1.0, 0.9).CGColor;
        ml.shadowOpacity = 0.75f;
        ml.shadowRadius = 4.0;
        ml.shadowOffset = CGSizeZero;
        CAShapeLayer *star = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(68.0, 23.0, 9.0, 9.0)].CGPath,
            [UIColor colorWithWhite:1 alpha:1], canvas);
        star.name = @"fx_moon_star";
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
- (CGFloat)thumbDiameterForHeight:(CGFloat)height2;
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
    /* 假人昼夜: 拇指(太阳/月亮符号)直径可按款式覆盖; 默认沿用真实开关内边距(2/31)。 */
    CGFloat diameter = [self thumbDiameterForHeight:height2];
    if (diameter > height2) diameter = height2;
    if (diameter < 0) diameter = 0;
    CGFloat inset = (height2 - diameter) * .5;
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

- (CGFloat)thumbDiameterForHeight:(CGFloat)height2 {
    CGFloat inset = MIN(height2 * (2.0 / 31.0), height2 * .1);
    return MAX(0, height2 - 2 * inset);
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
/* 显示效果对齐视频：
   - 轨道：开=晨光暖白+橙色发光描边，关=深夜蓝黑+淡冷光边，星河流淌微粒；
   - 轨道中层：居中的蓝色天空胶囊（云朵 + 黄色太阳 + 呼吸光晕 + 漂浮云朵/星点），
     开/关都常驻并持续播放动态；
   - 拇指：开=灰色太阳符号（右），关=白色弯月+星点（左），随进度滑动/淡入淡出；
   - 切换瞬间：粒子迸发。 */
@interface DIFXDayNightStyle : DIFXSlotStyle
@property (nonatomic, strong) CALayer *burstHost;
@property (nonatomic, strong) CALayer *skyCapsule;
@property (nonatomic, strong) CALayer *skyArt;
@end
@implementation DIFXDayNightStyle

- (instancetype)initWithThemeIndex:(NSInteger)index {
    self = [super initWithThemeIndex:index];
    if (self) {
        [self di_buildSkyCapsule];
        _burstHost = [CALayer layer];
        _burstHost.masksToBounds = NO;
        [self.root addSublayer:_burstHost];
    }
    return self;
}

- (void)di_buildSkyCapsule {
    CALayer *cap = [CALayer layer];
    cap.masksToBounds = YES;
    cap.backgroundColor = [UIColor clearColor].CGColor;

    CALayer *art = [CALayer layer];
    art.bounds = CGRectMake(0, 0, 100, 60);

    CAGradientLayer *sky = [CAGradientLayer layer];
    sky.frame = art.bounds;
    sky.startPoint = CGPointMake(0.5, 0.0);
    sky.endPoint = CGPointMake(0.5, 1.0);
    sky.colors = @[(__bridge id)diFXC(0.670, 0.892, 0.976, 1).CGColor,
                   (__bridge id)diFXC(0.435, 0.784, 0.933, 1).CGColor];
    [art addSublayer:sky];

    /* 黄色太阳 + 光晕 + 顶部高光 */
    CAShapeLayer *sunGlow = diFXShape(
        [UIBezierPath bezierPathWithOvalInRect:CGRectMake(40.0, 8.0, 40.0, 40.0)].CGPath,
        diFXC(1.0, 0.90, 0.52, 0.45), art);
    sunGlow.name = @"fx_sun_glow";
    diFXLoop(sunGlow, @"opacity", @(0.28), @(0.62), 1.6, YES, @"fx_sun_breath");
    CAShapeLayer *sun = diFXShape(
        [UIBezierPath bezierPathWithOvalInRect:CGRectMake(44.5, 12.5, 31.0, 31.0)].CGPath,
        diFXC(1.0, 0.835, 0.290, 1.0), art);
    sun.shadowColor = diFXC(1.0, 0.88, 0.40, 1.0).CGColor;
    sun.shadowOpacity = 0.85f;
    sun.shadowRadius = 5.0;
    sun.shadowOffset = CGSizeZero;
    diFXShape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(50.0, 15.0, 16.0, 10.0)].CGPath,
              diFXC(1.0, 0.925, 0.600, 0.85), art);
    (void)sun;

    /* 底部白云（固定云团：左下 + 中下） */
    UIBezierPath *cloud = [UIBezierPath bezierPath];
    diFXAppendPuff(cloud, 12.0, 48.0, 12.0);
    diFXAppendPuff(cloud, 25.0, 50.0, 10.0);
    diFXAppendPuff(cloud, 37.0, 55.0, 8.5);
    diFXAppendPuff(cloud, 52.0, 58.0, 8.0);
    (void)diFXShape(cloud.CGPath, [UIColor colorWithWhite:1 alpha:0.96], art);

    /* 漂浮小云朵：缓慢左右漂移 */
    UIBezierPath *floatCloud = [UIBezierPath bezierPath];
    diFXAppendPuff(floatCloud, 0.0, 0.0, 6.5);
    diFXAppendPuff(floatCloud, 8.0, 1.5, 5.0);
    diFXAppendPuff(floatCloud, -7.5, 2.0, 4.2);
    CAShapeLayer *drift = diFXShape(floatCloud.CGPath, [UIColor colorWithWhite:1 alpha:0.82], art);
    drift.position = CGPointMake(25.0, 40.0);
    diFXLoop(drift, @"position",
             [NSValue valueWithCGPoint:CGPointMake(20.0, 40.0)],
             [NSValue valueWithCGPoint:CGPointMake(42.0, 39.0)],
             5.2, YES, @"fx_cloud_drift");
    diFXLoop(drift, @"opacity", @(0.55), @(0.90), 2.6, YES, @"fx_cloud_fade");

    /* 星河流淌：细小光点缓慢上浮/闪烁 */
    for (NSUInteger i = 0; i < 7; i++) {
        CGFloat x = 10.0 + (CGFloat)((i * 29 + 7) % 78);
        CGFloat y = 14.0 + (CGFloat)((i * 17 + 3) % 34);
        CGFloat d = (i % 3 == 0) ? 1.9 : 1.1;
        CAShapeLayer *dot = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, d, d)].CGPath,
            [UIColor colorWithWhite:1 alpha:0.95], art);
        dot.opacity = 0.35f;
        diFXLoop(dot, @"opacity", @(0.15), @(0.85), 1.1 + (i % 4) * 0.4, YES, @"fx_star_twinkle");
        diFXLoop(dot, @"position", [NSValue valueWithCGPoint:dot.position],
                 [NSValue valueWithCGPoint:CGPointMake(dot.position.x + ((i % 2) ? 3.0 : -3.0),
                                                       dot.position.y - 5.0)],
                 2.6 + (i % 3) * 0.7, YES, @"fx_star_drift");
    }

    /* 胶囊描边柔光 */
    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = art.bounds;
    rim.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(art.bounds, 0.7, 0.7)
                                         cornerRadius:29.3].CGPath;
    rim.fillColor = [UIColor clearColor].CGColor;
    rim.strokeColor = [UIColor colorWithWhite:1 alpha:0.42].CGColor;
    rim.lineWidth = 1.0;
    [art addSublayer:rim];

    [cap addSublayer:art];
    self.skyCapsule = cap;
    self.skyArt = art;
    [self.root insertSublayer:cap below:self.thumb];
}

- (CALayer *)builtinArtForSlot:(NSUInteger)slot eye:(BOOL)eye on:(BOOL)on {
    (void)eye;
    if (slot < 2) return diFXDayNightTrackArt(on);
    return diFXDayNightKnobArt(on);
}
- (CGFloat)hostCornerRadiusForSlot:(NSUInteger)slot size:(CGSize)size {
    if (slot >= 2) return 0.0;
    return size.height * .5;
}
- (CGFloat)thumbDiameterForHeight:(CGFloat)height2 {
    /* 视频里的太阳/月亮是较小的符号拇指(约 62% 轨道高度) */
    return height2 * 0.62;
}
- (UIBezierPath *)thumbShadowPathForBounds:(CGRect)bounds {
    (void)bounds;
    return [UIBezierPath bezierPath];   /* 透明底符号不做方形投影 */
}
- (void)layoutArtworkAnimated:(BOOL)allowAnim fromProgress:(CGFloat)oldProgress
                     oldThumb:(CGPoint)oldThumb oldOpacities:(NSArray<NSNumber *> *)oldOpacities {
    [super layoutArtworkAnimated:allowAnim fromProgress:oldProgress
                        oldThumb:oldThumb oldOpacities:oldOpacities];
    CGSize size = self.root.bounds.size;
    CGFloat w = size.width, h = size.height;
    if (w < 12 || h < 8 || !self.skyCapsule) {
        if (self.skyCapsule) self.skyCapsule.opacity = 0.0f;
        return;
    }
    CGFloat trackH = MIN(h, w);
    CGFloat trackY = (h - trackH) * .5;
    /* 窄比例(真实 UISwitch 51:31)下让天空胶囊落在左右两个拇指位置之间;
       宽比例(设置页放大预览 / 宽屏)则用 54% 宽度, 与视频一致。 */
    CGFloat skyW = MIN(w * 0.54, MAX(w * 0.34, w - trackH));
    CGFloat skyH = trackH * 0.74;
    CGRect skyRect = CGRectMake((w - skyW) * .5, trackY + (trackH - skyH) * .5, skyW, skyH);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.skyCapsule.frame = skyRect;
    self.skyCapsule.cornerRadius = skyH * .5;
    self.skyArt.anchorPoint = CGPointMake(0.5, 0.5);
    self.skyArt.bounds = CGRectMake(0, 0, 100, 60);
    self.skyArt.position = CGPointMake(skyW * .5, skyH * .5);
    self.skyArt.transform = CATransform3DMakeScale(skyW / 100.0, skyH / 60.0, 1.0);
    self.skyCapsule.opacity = 1.0f;
    [CATransaction commit];
}
- (void)syncRotation {
    /* 粒子昼夜的太阳/月亮符号不旋转, 只有云朵/太阳光晕/星点粒子在动 */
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
    CGFloat d = [self thumbDiameterForHeight:height2];
    CGFloat inset = (height2 - d) * .5;
    CGFloat physical = self.rtl ? 1 - self.progress : self.progress;
    CGFloat travel = MAX(0, w - d - 2 * inset);
    CGPoint c = CGPointMake(inset + d * .5 + travel * physical, h * .5);
    UIColor *accent = on ? diFXC(1.0, 0.70, 0.28, 1) : diFXC(0.58, 0.64, 1.0, 1);
    for (NSInteger i = 0; i < 14; i++) {
        CAShapeLayer *dot = [CAShapeLayer layer];
        CGFloat sz = MAX(1.8, d * ((i % 3 == 0) ? 0.14 : 0.09));
        dot.bounds = CGRectMake(0, 0, sz, sz);
        dot.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz, sz)
                                              cornerRadius:sz * .3].CGPath;
        dot.position = c;
        dot.fillColor = ((i % 4) == 0 ? [UIColor whiteColor] : accent).CGColor;
        dot.opacity = 0.0f;
        [self.burstHost addSublayer:dot];
        CGFloat ang = ((CGFloat)i / 14.0) * (CGFloat)M_PI * 2.0 + (CGFloat)(i % 3) * 0.22;
        CGFloat dist = d * (0.55 + (CGFloat)(i % 4) * 0.16);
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


#pragma mark - 引擎偏好（主题索引）读取

static NSInteger gDIFXThemeCached = -2;   /* -2=未知, 否则为 builtinTheme */
static BOOL gDIFXAnimateCached = YES;
static BOOL gDIFXRotateCached = YES;
static double gDIFXRotationCached = 2.4;

static void diFXPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                     CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    gDIFXThemeCached = -2;
}

static void diFXClearPrefsCache(void) { gDIFXThemeCached = -2; }

static NSDictionary *diFXReadPrefsPlist(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, ".jbroot-")) continue;
        NSString *ps = [NSString stringWithUTF8String:path];
        NSRange r = [ps rangeOfString:@".jbroot-"];
        if (r.location == NSNotFound) continue;
        NSUInteger end = r.location;
        while (end < ps.length) {
            if ([ps characterAtIndex:end] == '/') break;
            end++;
        }
        if (end <= r.location) continue;
        NSString *root = [ps substringToIndex:end];
        NSString *cand = [root stringByAppendingPathComponent:
            @"var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
        if (cand && ![paths containsObject:cand]) [paths addObject:cand];
        NSString *cand2 = [root stringByAppendingPathComponent:
            @"var/jb/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
        if (cand2 && ![paths containsObject:cand2]) [paths addObject:cand2];
    }
    [paths addObject:@"/var/jb/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
    [paths addObject:@"/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
    for (NSString *path in paths) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length < 8) continue;
        id pl = nil;
        @try {
            pl = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                            format:NULL error:NULL];
        } @catch (NSException *e) { pl = nil; }
        if ([pl isKindOfClass:[NSDictionary class]]) return pl;
    }
    @try {
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.saoqiang.switchart"];
        id s = [d persistentDomainForName:@"com.saoqiang.switchart"];
        if ([s isKindOfClass:[NSDictionary class]]) return s;
    } @catch (NSException *e) { }
    return nil;
}

static void diFXEnsurePrefsLoaded(void) {
    if (gDIFXThemeCached != -2) return;
    NSDictionary *dict = diFXReadPrefsPlist();
    NSInteger theme = 0;
    BOOL animate = YES, rotate = YES;
    double rs = 2.4;
    if (dict) {
        id v = dict[@"builtinTheme"];
        if ([v respondsToSelector:@selector(integerValue)]) theme = [v integerValue];
        id a = dict[@"animate"];
        if ([a respondsToSelector:@selector(boolValue)]) animate = [a boolValue];
        id r = dict[@"rotate"];
        if ([r respondsToSelector:@selector(boolValue)]) rotate = [r boolValue];
        id s = dict[@"rotationSeconds"];
        if ([s respondsToSelector:@selector(doubleValue)]) {
            double d = [s doubleValue];
            if (d > 0.05 && d < 100.0) rs = d;
        }
    }
    gDIFXThemeCached = theme;
    gDIFXAnimateCached = animate;
    gDIFXRotateCached = rotate;
    gDIFXRotationCached = rs;
}

static NSInteger diFXCurrentTheme(void) {
    diFXEnsurePrefsLoaded();
    return gDIFXThemeCached;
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
        if (sel_isEqual(method_getName(list[i]), sel)) { found = list[i]; break; }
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

static void diFXHookArtViewClass(Class c, int *changed);

static void diFXHookClass(Class c, int *changed) {
    diFXHookClassMethod(c, diFXUpdateSel, (IMP)diFXSceneUpdateHook,
                        gDIFXOrigUpdateIMPs, changed, "update");
    diFXHookClassMethod(c, diFXCustomSel, (IMP)diFXSetCustomImagesHook,
                        gDIFXOrigCustomIMPs, changed, "customImages");
    diFXHookClassMethod(c, diFXProgressSel, (IMP)diFXSetProgressHook,
                        gDIFXOrigProgressIMPs, changed, "progress");
    const char *cname = class_getName(c);
    if (cname && strcmp(cname, "SaoqiangSwitchArtView") == 0) {
        diFXHookArtViewClass(c, changed);
    }
}

static char kDIFXArtRendererKey;
static SEL diFXViewLayoutSel, diFXViewUpdateOnSel, diFXViewSetProgressSel, diFXViewReloadSel;
static CFMutableDictionaryRef gDIFXOrigViewLayoutIMPs, gDIFXOrigViewUpdateOnIMPs;
static CFMutableDictionaryRef gDIFXOrigViewProgressIMPs, gDIFXOrigViewReloadIMPs;

typedef void (*diFXViewVoidFn)(id, SEL);
typedef void (*diFXViewUpdateOnFn)(id, SEL, BOOL, BOOL);
typedef void (*diFXViewProgressFn)(id, SEL, double);

static UISwitch *diFXFindSwitchForArtView(UIView *view) {
    UIView *p = view.superview;
    for (int i = 0; i < 5 && p; i++, p = p.superview) {
        if ([p isKindOfClass:[UISwitch class]]) return (UISwitch *)p;
    }
    return nil;
}

static void diFXArtSyncView(id obj, BOOL hasOn, BOOL on, BOOL animated) {
    if (![obj isKindOfClass:[UIView class]]) return;
    UIView *view = (UIView *)obj;
    NSInteger theme = diFXCurrentTheme();
    DIFXSlotStyle *slot = objc_getAssociatedObject(view, &kDIFXArtRendererKey);
    if (theme != kDIFXThemeParticle) {
        if (slot) {
            CALayer *root = slot.root;
            @try { [slot remove]; } @catch (NSException *e) { }
            objc_setAssociatedObject(view, &kDIFXArtRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            (void)root;
        }
        for (CALayer *l in [view.layer.sublayers copy]) {
            if (!slot || l != slot.root) l.hidden = NO;
        }
        return;
    }
    if (!slot) {
        slot = [[DIFXDayNightStyle alloc] initWithThemeIndex:(NSInteger)kDIFXThemeParticle];
        objc_setAssociatedObject(view, &kDIFXArtRendererKey, slot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view.layer addSublayer:slot.root];
    }
    /* 隐藏引擎自己的艺术层, 但保留其内部状态更新 */
    for (CALayer *l in [view.layer.sublayers copy]) {
        if (l != slot.root) l.hidden = YES;
    }
    if (view.layer.sublayers.lastObject != slot.root) [view.layer addSublayer:slot.root];

    CGRect b = view.bounds;
    if (b.size.width < 6.0 || b.size.height < 4.0) return;
    CGRect rect = CGRectMake(0, 0, b.size.width, b.size.height);
    BOOL state = on;
    if (!hasOn) {
        UISwitch *sw = diFXFindSwitchForArtView(view);
        if (sw) state = sw.isOn;
        else if (slot.hasState) state = slot.lastOn;
        else state = YES;
    }
    BOOL motion = gDIFXAnimateCached;
    BOOL rotate = gDIFXRotateCached;
    double rs = gDIFXRotationCached;
    BOOL needInit = !slot.hasState ||
        fabs(slot.builtSize.width - rect.size.width) > 0.01 ||
        fabs(slot.builtSize.height - rect.size.height) > 0.01;
    if (needInit) {
        [slot updateWithBounds:rect on:state enabled:YES motion:motion rotate:rotate
                   transition:0.0 customImages:nil rotationSeconds:rs rtl:NO];
    } else {
        [slot previewSetOn:state animated:animated];
    }
}

static void diFXArtLayoutHook(id self, SEL _cmd) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigViewLayoutIMPs);
    if (orig) ((diFXViewVoidFn)orig)(self, _cmd);
    DIFXSlotStyle *slot = objc_getAssociatedObject(self, &kDIFXArtRendererKey);
    if (slot || diFXCurrentTheme() == kDIFXThemeParticle) {
        @try { diFXArtSyncView(self, NO, NO, NO); } @catch (NSException *e) { }
    }
}

static void diFXArtUpdateOnHook(id self, SEL _cmd, BOOL on, BOOL animated) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigViewUpdateOnIMPs);
    if (orig) ((diFXViewUpdateOnFn)orig)(self, _cmd, on, animated);
    if (diFXCurrentTheme() == kDIFXThemeParticle) {
        @try { diFXArtSyncView(self, YES, on, animated); } @catch (NSException *e) { }
    }
}

static void diFXArtProgressHook(id self, SEL _cmd, double progress) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigViewProgressIMPs);
    if (orig) ((diFXViewProgressFn)orig)(self, _cmd, progress);
    if (diFXCurrentTheme() == kDIFXThemeParticle) {
        @try {
            DIFXSlotStyle *slot = objc_getAssociatedObject(self, &kDIFXArtRendererKey);
            if (!slot) {
                diFXArtSyncView(self, NO, NO, NO);
                slot = objc_getAssociatedObject(self, &kDIFXArtRendererKey);
            }
            if (slot) [slot setInteractiveProgress:(CGFloat)progress rtl:NO];
        } @catch (NSException *e) { }
    }
}

static void diFXArtReloadMediaHook(id self, SEL _cmd) {
    diFXClearPrefsCache();
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigViewReloadIMPs);
    if (orig) ((diFXViewVoidFn)orig)(self, _cmd);
    @try { diFXArtSyncView(self, NO, NO, NO); } @catch (NSException *e) { }
}

static void diFXHookArtViewClass(Class c, int *changed) {
    if (!c) return;
    if (!diFXViewLayoutSel) {
        diFXViewLayoutSel = NSSelectorFromString(@"layoutSubviews");
        diFXViewUpdateOnSel = NSSelectorFromString(@"saoqiang_switchart_updateOn:animated:");
        diFXViewSetProgressSel = NSSelectorFromString(@"saoqiang_switchart_setProgress:");
        diFXViewReloadSel = NSSelectorFromString(@"saoqiang_switchart_reloadMedia");
        gDIFXOrigViewLayoutIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigViewUpdateOnIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigViewProgressIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigViewReloadIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
    }
    diFXHookClassMethod(c, diFXViewLayoutSel, (IMP)diFXArtLayoutHook,
                        gDIFXOrigViewLayoutIMPs, changed, "viewLayout");
    diFXHookClassMethod(c, diFXViewUpdateOnSel, (IMP)diFXArtUpdateOnHook,
                        gDIFXOrigViewUpdateOnIMPs, changed, "viewUpdateOn");
    diFXHookClassMethod(c, diFXViewSetProgressSel, (IMP)diFXArtProgressHook,
                        gDIFXOrigViewProgressIMPs, changed, "viewProgress");
    diFXHookClassMethod(c, diFXViewReloadSel, (IMP)diFXArtReloadMediaHook,
                        gDIFXOrigViewReloadIMPs, changed, "viewReload");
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
        "OBJC_CLASS_$_SaoqiangSwitchArtReferenceScene",
        "OBJC_CLASS_$_SaoqiangSwitchArtView"
    };
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t i = 0; i < imageCount; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, "SaoqiangSwitchArt")) continue;
        void *handle = dlopen(path, RTLD_LAZY | RTLD_NOLOAD);
        if (!handle) continue;
        for (int k = 0; k < 5; k++) {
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
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            diFXPrefsChangedCallback, CFSTR("com.saoqiang.switchart.preferences-changed"),
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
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
