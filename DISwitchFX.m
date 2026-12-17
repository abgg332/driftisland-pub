// 漂流岛 DISwitchFX 3.2.38
//
// 全局开关「新款式」渲染层 —— 接入内嵌骚强动态开关引擎的 Scene 渲染层。
// 原版 SaoqiangSwitchArt*Scene 的
//   -updateInLayer:bounds:theme:on:rtl:enabled:scale:motion:rotate:transition:
// 被本文件接管；当 theme 等于本文件注册的款式索引时，用我们自己的可复用款式框架绘制，
// 其余主题照常交回原实现。设置页预览卡片与系统开关调用同一个 Scene 方法，预览与实机一致。
//
// 可复用框架（以后加新款式只写一个 DIFXSlotStyle 子类并 register 即可）：
//   1) DIFXStyleRegistry：主题索引 -> 渲染器类；钩子收到 theme 时查表创建/复用渲染器。
//   2) DIFXSlotStyle：四素材槽基类（轨道关/轨道开/拇指关/拇指开）。
//      - 内置绘制：子类提供四个槽的程序化图像函数；
//      - 素材覆盖：引擎通过 -setCustomImages: 下发的 4 张图（可为 GIF）优先，
//        与源码 SaoqiangSwitchArtView 的素材优先级一致；
//      - 布局/进度/翻转动画/指纹旋转全部在基类完成，子类只关心画面。
//   3) DIFXStarEyeStyle：第一套新款式「星瞳」——移植自骚强开关 0.1.3 源码
//      SaoqiangSwitchArtArtwork.h / SaoqiangSwitchArtView.m：
//      拇指 = 动态赤瞳（径向渐变 + 三勾玉 + 瞳孔呼吸 + 高光环），
//      轨道 = 星河（渐变 + 16 颗闪烁星点 + 3 颗流星）。
//
// 素材语义（学自 0.1.3 源码）：
//   - 四个槽位固定顺序：trackOff, trackOn, knobOff, knobOn；
//   - 每个槽位独立：有自定义素材（PNG/JPEG/GIF）就显示素材，否则显示该槽内置画；
//   - GIF 用 UIImage.images 逐帧时长（引擎解码时关联在 saoqiang_switchart_decodedFrameDurations）
//     通过 CAKeyframeAnimation(contents) 逐帧播放；
//   - 开关状态只决定哪两个槽位可见（关：trackOff+knobOff；开：trackOn+knobOn），
//     素材本身动画不随开关状态暂停。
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

#define kDIFXThemeStarEye 1L   /* 原「须佐与夜凯」索引，已从主题菜单删除，改为新款式「星瞳」 */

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

/* ============================ 内置程序画（源自 0.1.3 源码） ============================ */

/* 四槽内置画：eye=YES 为拇指（赤瞳），eye=NO 为轨道（星河）；on 区分开/关配色。
   返回画布 layer，尺寸 100x(eye?100:60)，中心缩放由基类布局统一处理。 */
static CALayer *diFXProceduralArt(BOOL eye, BOOL on) {
    CALayer *canvas = [CALayer layer];
    canvas.bounds = CGRectMake(0, 0, 100, eye ? 100 : 60);
    CAGradientLayer *background = [CAGradientLayer layer];
    background.frame = canvas.bounds;
    background.startPoint = CGPointMake(0, 0);
    background.endPoint = CGPointMake(1, 1);
    if (eye) {
        background.type = kCAGradientLayerRadial;
        background.startPoint = CGPointMake(.43, .40);
        background.endPoint = CGPointMake(1.0, 1.0);
        background.colors = on ? @[
            (__bridge id)diFXC(1.0, .40, .50, 1).CGColor,
            (__bridge id)diFXC(.98, .10, .27, 1).CGColor,
            (__bridge id)diFXC(.64, .035, .14, 1).CGColor] : @[
            (__bridge id)diFXC(1.0, .47, .78, 1).CGColor,
            (__bridge id)diFXC(.81, .16, .68, 1).CGColor,
            (__bridge id)diFXC(.46, .08, .56, 1).CGColor];
        background.locations = @[@0, @.65, @1];
    } else {
        background.colors = on ? @[
            (__bridge id)diFXC(.12, .37, .73, 1).CGColor,
            (__bridge id)diFXC(.30, .33, .77, 1).CGColor,
            (__bridge id)diFXC(.55, .20, .53, 1).CGColor] : @[
            (__bridge id)diFXC(.22, .25, .62, 1).CGColor,
            (__bridge id)diFXC(.40, .27, .73, 1).CGColor,
            (__bridge id)diFXC(.49, .22, .59, 1).CGColor];
        background.locations = @[@0, @.55, @1];
    }
    [canvas addSublayer:background];
    if (eye) {
        UIColor *ink = diFXC(.035, .008, .08, 1);
        CAShapeLayer *ring = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(23, 23, 54, 54)].CGPath,
            UIColor.clearColor, canvas);
        ring.strokeColor = [UIColor colorWithWhite:0 alpha:.62].CGColor;
        ring.lineWidth = 2;
        CALayer *lobes = [CALayer layer];
        lobes.frame = canvas.bounds;
        [canvas addSublayer:lobes];
        for (NSUInteger i = 0; i < 3; i++) {
            CALayer *arm = [CALayer layer];
            arm.frame = canvas.bounds;
            arm.transform = CATransform3DMakeRotation(i * M_PI * 2 / 3, 0, 0, 1);
            [lobes addSublayer:arm];
            UIBezierPath *path = [UIBezierPath bezierPath];
            [path moveToPoint:CGPointMake(49, 13)];
            [path addCurveToPoint:CGPointMake(63, 32) controlPoint1:CGPointMake(63, 12) controlPoint2:CGPointMake(70, 23)];
            [path addCurveToPoint:CGPointMake(51, 32) controlPoint1:CGPointMake(60, 36) controlPoint2:CGPointMake(54, 36)];
            [path addCurveToPoint:CGPointMake(55, 24) controlPoint1:CGPointMake(48, 28) controlPoint2:CGPointMake(51, 24)];
            [path addCurveToPoint:CGPointMake(49, 13) controlPoint1:CGPointMake(56, 19) controlPoint2:CGPointMake(53, 16)];
            [path closePath];
            diFXShape(path.CGPath, ink, arm);
        }
        CAShapeLayer *pupil = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(39, 39, 22, 22)].CGPath, ink, canvas);
        diFXLoop(pupil, @"opacity", @1, @.62, 1.7, YES, @"fx_pupil_pulse");
        CAShapeLayer *edge = diFXShape(
            [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 96, 96)].CGPath,
            UIColor.clearColor, canvas);
        edge.strokeColor = [UIColor colorWithWhite:1 alpha:.85].CGColor;
        edge.lineWidth = 2;
        diFXShape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(44, 44, 4, 4)].CGPath,
                  [UIColor colorWithWhite:1 alpha:.75], canvas);
    } else {
        for (NSUInteger i = 0; i < 16; i++) {
            CGFloat x = 4 + (i * 37 % 91), y = 5 + (i * 19 % 49);
            CGFloat diameter = i % 3 ? 1.2 : 2.0;
            CAShapeLayer *star = diFXShape(
                [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, diameter, diameter)].CGPath,
                [UIColor colorWithRed:.86 green:.94 blue:1 alpha:1], canvas);
            diFXLoop(star, @"opacity", @(.60 + (i % 4) * .10), @1,
                     1.1 + (i % 5) * .29, YES, @"fx_star_twinkle");
        }
        for (NSUInteger i = 0; i < 3; i++) {
            CALayer *meteor = [CALayer layer];
            meteor.bounds = CGRectMake(0, 0, 30, 2.4);
            meteor.position = CGPointMake(17 + i * 28, 12 + i * 15);
            meteor.transform = CATransform3DMakeRotation(-.52, 0, 0, 1);
            CAGradientLayer *tail = [CAGradientLayer layer];
            tail.frame = meteor.bounds;
            tail.startPoint = CGPointMake(0, .5);
            tail.endPoint = CGPointMake(1, .5);
            tail.colors = @[(__bridge id)[UIColor colorWithWhite:1 alpha:0].CGColor,
                            (__bridge id)diFXC(.88, .97, 1, 1).CGColor];
            [meteor addSublayer:tail];
            [canvas addSublayer:meteor];
            CAKeyframeAnimation *travel = [CAKeyframeAnimation animationWithKeyPath:@"position"];
            travel.values = @[[NSValue valueWithCGPoint:CGPointMake(-25, 45 + i * 15)],
                              [NSValue valueWithCGPoint:CGPointMake(125, -30 + i * 15)]];
            travel.duration = 2.2 + i * .6;
            travel.timeOffset = i * .7;
            travel.repeatCount = HUGE_VALF;
            travel.removedOnCompletion = NO;
            [meteor addAnimation:travel forKey:@"fx_meteor"];
        }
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
         rotationSeconds:(double)rotationSeconds rtl:(BOOL)rtl { }
- (void)setInteractiveProgress:(CGFloat)progress rtl:(BOOL)rtl { }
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
        host.masksToBounds = YES;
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
        if (!art) art = diFXProceduralArt(i >= 2, i % 2 != 0);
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
        if (!art) art = builtin ? diFXProceduralArt(i >= 2, i % 2 != 0) : diFXImageLayer((UIImage *)want);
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
    CGFloat inset = MIN(2.0, height2 * .1);
    CGFloat diameter = MAX(0, height2 - 2 * inset);
    CGFloat physical = self.rtl ? 1 - self.progress : self.progress;
    CGFloat travel = MAX(0, width - diameter - 2 * inset);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.thumb.bounds = CGRectMake(0, 0, diameter, diameter);
    CGPoint newThumb = CGPointMake(inset + diameter * .5 + travel * physical, CGRectGetMidY(track));
    self.thumb.position = newThumb;
    self.thumb.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.thumb.bounds].CGPath;
    /* 旋转层不可用 frame，只用 bounds + position */
    self.rotor.bounds = self.thumb.bounds;
    self.rotor.position = CGPointMake(diameter * .5, diameter * .5);
    for (NSUInteger i = 0; i < 4; i++) {
        CALayer *host = self.hosts[i];
        host.bounds = CGRectMake(0, 0, (i < 2 ? track : self.thumb.bounds).size.width,
                                 (i < 2 ? track : self.thumb.bounds).size.height);
        host.position = i < 2 ? CGPointMake(CGRectGetMidX(track), CGRectGetMidY(track))
                              : CGPointMake(CGRectGetMidX(self.thumb.bounds), CGRectGetMidY(self.thumb.bounds));
        host.cornerRadius = CGRectGetHeight(host.bounds) * .5;
        host.opacity = (float)(i % 2 ? self.progress : 1 - self.progress);
        CALayer *art = host.sublayers.firstObject;
        if (!art) continue;
        BOOL builtin = self.slotIsBuiltin.count == 4 ? [self.slotIsBuiltin[i] boolValue] : YES;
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
        if (oldThumb.x != 0 || oldThumb.y != 0) {
            CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
            move.fromValue = [NSValue valueWithCGPoint:oldThumb];
            move.toValue = [NSValue valueWithCGPoint:newThumb];
            move.duration = .22;
            move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [self.thumb addAnimation:move forKey:@"fx_move"];
        }
        if (oldOpacities.count == 4) {
            for (NSUInteger i = 0; i < 4; i++) {
                CALayer *host = self.hosts[i];
                CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue = oldOpacities[i];
                fade.toValue = @(host.opacity);
                fade.duration = .22;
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

- (void)updateWithBounds:(CGRect)bounds on:(BOOL)on enabled:(BOOL)enabled motion:(BOOL)motion
                  rotate:(BOOL)rotate transition:(double)transition customImages:(NSArray *)images
         rotationSeconds:(double)rotationSeconds rtl:(BOOL)rtl {
    if (!self.rotateOn) self.rotateOn = YES;
    self.rtl = rtl;
    self.motionOn = motion;
    self.rotateOn = rotate && motion;
    self.rotationSeconds = rotationSeconds > 0.05 ? rotationSeconds : 2.4;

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
    [self layoutArtworkAnimated:(changed && !sizeChanged && motion && transition >= 0)
                      fromProgress:0 oldThumb:oldThumb oldOpacities:oldOpacities];
    [self syncRotation];

    self.root.opacity = enabled ? 1.0f : 0.45f;
    self.lastOn = on;
    self.hasState = YES;
    (void)mediaChanged;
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

/* ==================== 新款式「星瞳」：赤瞳拇指 + 星河轨道 ==================== */
@interface DIFXStarEyeStyle : DIFXSlotStyle
@end
@implementation DIFXStarEyeStyle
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
        diFXRegisterStyleClass(kDIFXThemeStarEye, [DIFXStarEyeStyle class]);
    });
}

static Class diFXStyleClassForTheme(NSInteger theme) {
    diFXEnsureRegistry();
    return gDIFXStyleClasses[@(theme)];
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
