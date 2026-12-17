#import "DISaoqiangThemePage.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

/* 3.2.32.2 —— 全局开关主题页(按视频排版重做):
   两列网格卡片, 每格一个开关主题预览(原版 SaoqiangSwitchArtPrefsPreview 绘制) + 主题名,
   点击卡片直接写入 builtinTheme 并通知引擎立即生效。
   不显示任何说明文字, 也不再保留自定义素材区。 */

static NSString *const kDISQDomain = @"com.saoqiang.switchart";
static NSString *const kDISQThemeKey = @"builtinTheme";
static NSString *const kDISQChangedNote = @"com.saoqiang.switchart.preferences-changed";

/* 保留的 6 个原版主题(原 theme 索引) */
static NSArray<NSDictionary *> *DISQThemeList(void) {
    static NSArray<NSDictionary *> *list = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        list = @[
            @{@"title": @"鸦群与白鸽", @"index": @0},
            @{@"title": @"彩虹云",     @"index": @2},
            @{@"title": @"写轮眼·蓝",  @"index": @10},
            @{@"title": @"写轮眼·绿",  @"index": @13},
            @{@"title": @"果冻",       @"index": @14},
            @{@"title": @"昼夜",       @"index": @15},
            /* 3.2.38: 新款式「星瞳」——拇指动态赤瞳 + 轨道星河流星
               渲染由 DISwitchFX.dylib 的款式框架接管主题索引 1（原须佐与夜凯，已从菜单删除） */
            @{@"title": @"星瞳",       @"index": @1},
        ];
    });
    return list;
}

/* 3.2.38: 引擎在 RootHide 下通过 jbroot() 直接读/写 canonical plist:
   <jbroot>/var/mobile/Library/Preferences/com.saoqiang.switchart.plist
   只写 CFPreferences 在越狱环境下不一定落到该文件，所以这里按引擎同样的路径读写，
   并同步镜像到 NSUserDefaults suite 与 CFPreferences，保证系统开关立刻读到新主题。 */
static NSString *DISQCanonicalPrefsPath(void) {
    static NSString *path = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *rel = @"/var/mobile/Library/Preferences/com.saoqiang.switchart.plist";
        NSString *candidate = [NSBundle bundleForClass:[DISaoqiangThemePage class]].bundlePath ?: @"";
        NSRange r = [candidate rangeOfString:@".jbroot-"];
        if (r.location != NSNotFound) {
            NSUInteger end = r.location;
            while (end < candidate.length) {
                unichar c = [candidate characterAtIndex:end];
                if (c == '/') break;
                end++;
            }
            if (end > r.location) {
                path = [[candidate substringToIndex:end] stringByAppendingString:rel];
            }
        }
        if (!path.length) path = rel;
    });
    return path;
}

static void DISQInstallStyleHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        typedef void (*DISQInstallFn)(void);
        DISQInstallFn fn = (DISQInstallFn)dlsym(RTLD_DEFAULT, "diFXInstallSceneHooks");
        if (!fn) {
            /* 设置进程若没被过滤器注入, 直接按同 jbroot 根路径 load 自己的款式 dylib */
            NSString *bundlePath = [NSBundle bundleForClass:[DISaoqiangThemePage class]].bundlePath ?: @"";
            NSRange r = [bundlePath rangeOfString:@".jbroot-"];
            NSString *root = @"";
            if (r.location != NSNotFound) {
                NSUInteger end = r.location;
                while (end < bundlePath.length) {
                    unichar c = [bundlePath characterAtIndex:end];
                    if (c == '/') break;
                    end++;
                }
                if (end > r.location) root = [bundlePath substringToIndex:end];
            }
            if (!root.length) root = [bundlePath stringByDeletingLastPathComponent]; /* 兜底同层 */
            NSString *fxPath = [root stringByAppendingPathComponent:
                @"Library/MobileSubstrate/DynamicLibraries/DISwitchFX.dylib"];
            if (![[NSFileManager defaultManager] fileExistsAtPath:fxPath]) {
                /* jbroot 目录层级: <bundle>/../.. 不是安装根, 尝试向上取 .jbroot-* 前缀之外的常规路径 */
                fxPath = @"/var/jb/Library/MobileSubstrate/DynamicLibraries/DISwitchFX.dylib";
            }
            void *h = dlopen(fxPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
            if (!h) h = dlopen("/Library/MobileSubstrate/DynamicLibraries/DISwitchFX.dylib", RTLD_NOW | RTLD_GLOBAL);
            if (h) fn = (DISQInstallFn)dlsym(RTLD_DEFAULT, "diFXInstallSceneHooks");
            if (!fn) fn = (DISQInstallFn)dlsym(h, "diFXInstallSceneHooks");
        }
        if (fn) {
            @try { fn(); } @catch (NSException *e) { }
        }
    });
}

static NSDictionary *DISQReadPrefsDict(void) {
    NSDictionary *dict = nil;
    @try {
        NSData *data = [NSData dataWithContentsOfFile:DISQCanonicalPrefsPath()];
        if (data.length) {
            id pl = [NSPropertyListSerialization propertyListWithData:data
                                                              options:NSPropertyListImmutable
                                                               format:NULL error:NULL];
            if ([pl isKindOfClass:[NSDictionary class]]) dict = pl;
        }
    } @catch (NSException *e) { }
    if (!dict) {
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDISQDomain];
        id s = [d persistentDomainForName:kDISQDomain];
        if ([s isKindOfClass:[NSDictionary class]]) dict = s;
    }
    return dict;
}

static NSInteger DISQReadTheme(void) {
    id v = DISQReadPrefsDict()[kDISQThemeKey];
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDISQDomain);
    id cv = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)kDISQThemeKey,
                                                       (__bridge CFStringRef)kDISQDomain));
    if ([cv respondsToSelector:@selector(integerValue)]) return [cv integerValue];
    return 0;
}

static void DISQWriteTheme(NSInteger idx) {
    NSString *path = DISQCanonicalPrefsPath();
    NSMutableDictionary *dict = [DISQReadPrefsDict() mutableCopy] ?: [NSMutableDictionary dictionary];
    dict[kDISQThemeKey] = @(idx);
    @try {
        NSData *out = [NSPropertyListSerialization dataWithPropertyList:dict
                                                                 format:NSPropertyListBinaryFormat_v1_0
                                                                options:0 error:NULL];
        if (out) {
            [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                                      withIntermediateDirectories:YES attributes:nil error:NULL];
            [out writeToFile:path options:NSDataWritingAtomic error:NULL];
        }
    } @catch (NSException *e) { }
    @try {
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDISQDomain];
        [d setPersistentDomain:dict forName:kDISQDomain];
        [d synchronize];
    } @catch (NSException *e) { }
    CFPreferencesSetAppValue((__bridge CFStringRef)kDISQThemeKey,
                             (__bridge CFPropertyListRef)@(idx),
                             (__bridge CFStringRef)kDISQDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDISQDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kDISQChangedNote, NULL, NULL, YES);
}

#pragma mark - 主题卡片

@interface DISQThemeCard : UIControl
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL diSelected;
@property (nonatomic, strong, nullable) UIView *previewView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *usingLabel;
@property (nonatomic, strong) UIImageView *checkView;
- (instancetype)initWithTitle:(NSString *)title index:(NSInteger)index;
@end

@implementation DISQThemeCard

- (instancetype)initWithTitle:(NSString *)title index:(NSInteger)index {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _themeIndex = index;
    self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.layer.cornerRadius = 16.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;

    /* 原版预览视图: 传入独立偏好字典即可绘制指定主题 */
    Class pvCls = NSClassFromString(@"SaoqiangSwitchArtPrefsPreview");
    if (pvCls) {
        UIView *pv = [[pvCls alloc] initWithFrame:CGRectMake(0.0, 0.0, 290.0, 132.0)];
        if (pv) {
            pv.backgroundColor = [UIColor clearColor];
            pv.userInteractionEnabled = NO;
            SEL applySel = NSSelectorFromString(@"saoqiang_switchart_applyPreferences:");
            if ([pv respondsToSelector:applySel]) {
                NSDictionary *dict = @{
                    @"builtinTheme": @(index),
                    @"animate": @YES,
                    @"rotate": @YES,
                    @"rotationSeconds": @4.8
                };
                ((void (*)(id, SEL, id))objc_msgSend)(pv, applySel, dict);
            }
            SEL setOnSel = NSSelectorFromString(@"saoqiang_switchart_setOn:animated:");
            if ([pv respondsToSelector:setOnSel]) {
                ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(pv, setOnSel, YES, NO);
            }
            _previewView = pv;
            [self addSubview:pv];
        }
    }

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = title;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    _titleLabel.textColor = [UIColor labelColor];
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.8;
    [self addSubview:_titleLabel];

    _usingLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _usingLabel.text = @"使用中";
    _usingLabel.textAlignment = NSTextAlignmentCenter;
    _usingLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    _usingLabel.textColor = [UIColor systemBlueColor];
    _usingLabel.hidden = YES;
    [self addSubview:_usingLabel];

    _checkView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _checkView.contentMode = UIViewContentModeScaleAspectFit;
    _checkView.image = [UIImage systemImageNamed:@"circle"];
    _checkView.tintColor = [UIColor systemGray3Color];
    [self addSubview:_checkView];

    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (void)setDiSelected:(BOOL)sel {
    if (_diSelected == sel) return;
    _diSelected = sel;
    self.usingLabel.hidden = !sel;
    self.checkView.image = [UIImage systemImageNamed:(sel ? @"checkmark.circle.fill" : @"circle")];
    self.checkView.tintColor = sel ? [UIColor systemBlueColor] : [UIColor systemGray3Color];
    self.backgroundColor = sel ? [UIColor colorWithRed:0.902 green:0.937 blue:1.0 alpha:1.0]
                               : [UIColor secondarySystemGroupedBackgroundColor];
    self.accessibilityValue = sel ? @"使用中" : nil;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (self.previewView) {
        CGSize base = self.previewView.bounds.size;
        if (base.width > 1.0 && base.height > 1.0) {
            CGFloat s = MIN((w - 20.0) / base.width, (h * 0.54) / base.height);
            if (s > 0.0) {
                self.previewView.transform = CGAffineTransformMakeScale(s, s);
                self.previewView.center = CGPointMake(w / 2.0, h * 0.34);
            }
        }
    }
    self.titleLabel.frame = CGRectMake(8.0, h * 0.63, w - 16.0, 21.0);
    self.usingLabel.frame = CGRectMake(8.0, h * 0.63 + 21.0, w - 16.0, 15.0);
    self.checkView.frame = CGRectMake(w - 30.0, 12.0, 20.0, 20.0);
}

@end

#pragma mark - 主题网格页

@interface DISaoqiangThemePage ()
@property (nonatomic, assign) NSInteger currentTheme;
@property (nonatomic, strong) NSArray<DISQThemeCard *> *cards;
@property (nonatomic, strong) UILabel *currentLabel;
@end

@implementation DISaoqiangThemePage

- (void)viewDidLoad {
    [super viewDidLoad];
    DISQInstallStyleHooks();
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    self.currentTheme = DISQReadTheme();

    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectZero];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.alwaysBounceVertical = YES;
    [self.view addSubview:sv];

    UIStackView *root = [[UIStackView alloc] initWithFrame:CGRectZero];
    root.translatesAutoresizingMaskIntoConstraints = NO;
    root.axis = UILayoutConstraintAxisVertical;
    root.alignment = UIStackViewAlignmentFill;
    root.spacing = 12.0;
    [sv addSubview:root];

    /* 页头: 左「开关主题」, 右当前主题名 */
    UILabel *headLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    headLabel.text = @"开关主题";
    headLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
    headLabel.textColor = [UIColor labelColor];
    self.currentLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.currentLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    self.currentLabel.textColor = [UIColor systemBlueColor];
    self.currentLabel.textAlignment = NSTextAlignmentRight;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[headLabel, self.currentLabel]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8.0;
    [root addArrangedSubview:header];

    /* 两列网格: 6 个主题 -> 3 行 */
    NSArray<NSDictionary *> *themes = DISQThemeList();
    NSMutableArray<DISQThemeCard *> *cards = [NSMutableArray array];
    for (NSUInteger i = 0; i < themes.count; i += 2) {
        UIStackView *row = [[UIStackView alloc] initWithFrame:CGRectZero];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentFill;
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 12.0;
        for (NSUInteger j = i; j < MIN(i + 2, themes.count); j++) {
            NSDictionary *d = themes[j];
            DISQThemeCard *card = [[DISQThemeCard alloc] initWithTitle:d[@"title"]
                                                                 index:[d[@"index"] integerValue]];
            card.translatesAutoresizingMaskIntoConstraints = NO;
            [card addTarget:self action:@selector(di_cardTapped:)
           forControlEvents:UIControlEventTouchUpInside];
            [row addArrangedSubview:card];
            [cards addObject:card];
        }
        /* 奇数张卡片时补一个透明占位，保证最后一张仍占半行宽度 */
        if (MIN(i + 2, themes.count) - i == 1) {
            UIView *pad = [[UIView alloc] initWithFrame:CGRectZero];
            pad.backgroundColor = [UIColor clearColor];
            pad.translatesAutoresizingMaskIntoConstraints = NO;
            [row addArrangedSubview:pad];
        }
        [row.heightAnchor constraintEqualToConstant:146.0].active = YES;
        [root addArrangedSubview:row];
    }
    self.cards = [cards copy];

    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [sv.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [sv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [root.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:10.0],
        [root.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-24.0],
        [root.leadingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.leadingAnchor constant:16.0],
        [root.trailingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.trailingAnchor constant:-16.0],
    ]];

    [self di_refreshSelectionAnimated:NO];
}

- (void)di_refreshSelectionAnimated:(BOOL)animated {
    NSString *currentTitle = @"";
    for (DISQThemeCard *card in self.cards) {
        BOOL sel = (card.themeIndex == self.currentTheme);
        card.diSelected = sel;
        if (sel) {
            for (NSDictionary *d in DISQThemeList()) {
                if ([d[@"index"] integerValue] == self.currentTheme) { currentTitle = d[@"title"]; break; }
            }
        }
    }
    self.currentLabel.text = currentTitle;
    if (animated) {
        [UIView animateWithDuration:0.18 animations:^{
            [self.view layoutIfNeeded];
        }];
    }
}

- (void)di_cardTapped:(DISQThemeCard *)card {
    NSInteger idx = card.themeIndex;
    if (idx == self.currentTheme) return;
    self.currentTheme = idx;
    DISQWriteTheme(idx);
    [self di_refreshSelectionAnimated:YES];
    /* 轻微反馈 */
    [UIView animateWithDuration:0.10 animations:^{
        card.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.16 animations:^{
            card.transform = CGAffineTransformIdentity;
        }];
    }];
}

@end
