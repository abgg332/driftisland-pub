#import "MRWRWaveformSettingsController.h"
#import "MRWRColorPickerCell.h"
#import "MRWRPreferences.h"
#import "MRWRTheme.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@interface MRWRPreviewView : UIView
@property(nonatomic, copy) NSDictionary *values;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *captionLabel;
@property(nonatomic, strong) CAGradientLayer *gradient;
@property(nonatomic, strong) CAShapeLayer *barMask;
@end

@implementation MRWRPreviewView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _titleLabel = [UILabel new];
    _titleLabel.text = @"频谱颜色";
    _titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    _titleLabel.textColor = UIColor.labelColor;
    [self addSubview:_titleLabel];
    _captionLabel = [UILabel new];
    _captionLabel.font = [UIFont systemFontOfSize:13];
    _captionLabel.textColor = UIColor.secondaryLabelColor;
    _captionLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_captionLabel];
    _gradient = [CAGradientLayer layer];
    _barMask = [CAShapeLayer layer];
    _gradient.mask = _barMask;
    [self.layer addSublayer:_gradient];
    _values = MRWRReadPreferences();
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"波形颜色预览";
    return self;
}
- (void)setValues:(NSDictionary *)values {
    _values = [values copy];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    self.titleLabel.frame = CGRectMake(22, 18, MAX(0, width - 44), 24);
    self.captionLabel.frame = CGRectMake(22, 148, MAX(0, width - 44), 22);
    CGRect plot = CGRectMake(30, 58, MAX(0, width - 60), 76);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.gradient.frame = plot;
    self.barMask.frame = self.gradient.bounds;
    const CGFloat levels[] = {0.20,0.32,0.48,0.66,0.83,0.52,0.36,0.72,0.96,
        0.62,0.43,0.80,1.0,0.69,0.38,0.57,0.88,0.70,0.46,0.64,0.37,0.25,0.16};
    NSUInteger count = sizeof(levels) / sizeof(levels[0]);
    CGFloat step = CGRectGetWidth(plot) / count;
    CGFloat barWidth = MAX(2, MIN(8, step * 0.60));
    UIBezierPath *bars = [UIBezierPath bezierPath];
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat height = levels[i] * CGRectGetHeight(plot);
        CGRect bar = CGRectMake(i * step + (step - barWidth) * 0.5,
            (CGRectGetHeight(plot) - height) * 0.5, barWidth, height);
        [bars appendPath:[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:barWidth * 0.5]];
    }
    self.barMask.path = bars.CGPath;
    NSString *mode = self.values[@"colorMode"];
    NSMutableArray *colors = [NSMutableArray array];
    if ([mode isEqualToString:@"solid"]) {
        UIColor *color = MRWRColorFromHex(self.values[@"waveColor"], UIColor.systemBlueColor);
        [colors addObject:(__bridge id)color.CGColor];
        [colors addObject:(__bridge id)color.CGColor];
        self.captionLabel.text = @"单色波形";
    } else {
        for (NSUInteger i = 1; i <= 4; i++) {
            NSString *key = [NSString stringWithFormat:@"gradientColor%lu", (unsigned long)i];
            UIColor *color = MRWRColorFromHex(self.values[key], UIColor.systemBlueColor);
            [colors addObject:(__bridge id)color.CGColor];
        }
        self.captionLabel.text = [mode isEqualToString:@"artwork"]
            ? @"封面色在播放器中生效" : @"自定义渐变波形";
    }
    self.gradient.colors = colors;
    NSInteger direction = [self.values[@"gradientDirection"] integerValue];
    self.gradient.startPoint = direction == 1 ? CGPointMake(0.5,0) :
        direction == 0 ? CGPointMake(0,0.5) : CGPointMake(0,0);
    self.gradient.endPoint = direction == 1 ? CGPointMake(0.5,1) :
        direction == 0 ? CGPointMake(1,0.5) : CGPointMake(1,1);
    self.gradient.opacity = [self.values[@"enabled"] boolValue] ? 1.0 : 0.28;
    if (![self.values[@"enabled"] boolValue]) self.captionLabel.text = @"配色已关闭";
    self.accessibilityValue = self.captionLabel.text;
    [CATransaction commit];
}
@end

@interface MRWRWaveformSettingsController ()
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, copy) NSDictionary *values;
@property(nonatomic, strong) MRWRPreviewView *preview;
@property(nonatomic, copy) NSString *colorKey;
@property(nonatomic, weak) UIColorPickerViewController *activePicker;
@property(nonatomic) BOOL updatingPicker, colorWriteErrorShown;
@property(nonatomic, copy) NSString *runtimeStatus;
@end

@implementation MRWRWaveformSettingsController
- (void)loadView {
    UITableView *table = [[UITableView alloc] initWithFrame:UIScreen.mainScreen.bounds
        style:UITableViewStyleInsetGrouped];
    table.dataSource = self;
    table.delegate = self;
    self.tableView = table;
    self.view = table;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.values = MRWRReadPreferences();
    self.runtimeStatus = @"等待播放器连接";
    self.title = @"频谱颜色";
    self.tableView.backgroundColor = MRWRThemePageColor(self.traitCollection);
    self.tableView.tintColor = MRWRThemeAccent();
    self.tableView.rowHeight = 52;
    self.tableView.estimatedRowHeight = 52;
    self.tableView.sectionHeaderTopPadding = 8;
    /* 3.2.25: 移除顶部预览图与控制区(用户要求删除图片等装饰) */
    [self.tableView registerClass:MRWRColorPickerCell.class forCellReuseIdentifier:@"Color"];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.tableView.backgroundColor = MRWRThemePageColor(self.traitCollection);
    self.tableView.tintColor = MRWRThemeAccent();
    [self reloadValues];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
}
- (void)reloadValues {
    self.values = MRWRReadPreferences();
    if (self.preview.superview) self.preview.values = self.values;
    NSString *runtimeFile = [MRWRResolvedPreferencesPath().stringByDeletingLastPathComponent
        stringByAppendingPathComponent:@"org.local.mruwavecolorrebuild.runtime.plist"];
    NSDictionary *runtime = [NSDictionary dictionaryWithContentsOfFile:runtimeFile];
    NSString *state = runtime[@"state"];
    NSDate *updated = runtime[@"updatedAt"];
    BOOL fresh = [runtime[@"version"] isEqual:@"0.4.0"] &&
        [updated isKindOfClass:NSDate.class] &&
        fabs([updated timeIntervalSinceNow]) <= 120;
    if (![self.values[@"enabled"] boolValue]) self.runtimeStatus = @"配色已关闭";
    else if (!fresh) self.runtimeStatus = @"等待播放器连接";
    else if ([state isEqualToString:@"applied"]) self.runtimeStatus = @"最近已应用配色";
    else if ([state isEqualToString:@"hooked"]) self.runtimeStatus = @"已找到播放器";
    else if ([state isEqualToString:@"loaded"]) self.runtimeStatus = @"等待打开播放器";
    else self.runtimeStatus = @"等待播放器连接";
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 4;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    const NSInteger rows[] = {2, 3, 5, 3};
    return section >= 0 && section < 4 ? rows[section] : 0;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    NSArray *titles = @[@"基础设置", @"配色模式", @"颜色", @"渐变方向"];
    return titles[(NSUInteger)section];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) return @"仅调整系统原生波形的配色，保留原生频率和能量变化。背景默认透明。";
    if (section == 1) return @"单色模式使用波形颜色，自定义渐变使用下面四种颜色；封面渐变会从专辑封面自动取色。";
    if (section == 2) return @"单色模式使用波形颜色，自定义渐变使用下面四种颜色。";
    if (section == 3) return @"设置保存后会自动更新播放器。";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 2) {
        MRWRColorPickerCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Color" forIndexPath:indexPath];
        NSArray *keys = @[@"waveColor", @"gradientColor1", @"gradientColor2", @"gradientColor3", @"gradientColor4"];
        NSArray *titles = @[@"波形颜色", @"渐变颜色一", @"渐变颜色二", @"渐变颜色三", @"渐变颜色四"];
        [cell configureTitle:titles[(NSUInteger)indexPath.row] hex:self.values[keys[(NSUInteger)indexPath.row]]];
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Basic"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"Basic"];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = nil;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.backgroundColor = MRWRThemeCellColor(self.traitCollection);
    cell.tintColor = MRWRThemeAccent();
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    if (indexPath.section == 0 && indexPath.row == 0) {
        cell.textLabel.text = @"启用频谱配色";
        UISwitch *toggle = [UISwitch new];
        toggle.onTintColor = MRWRThemeAccent();
        toggle.on = [self.values[@"enabled"] boolValue];
        [toggle addTarget:self action:@selector(enabledChanged:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        cell.textLabel.text = @"流光显示";
        UISwitch *toggle = [UISwitch new];
        toggle.onTintColor = MRWRThemeAccent();
        toggle.on = [self.values[@"flowEnabled"] boolValue];
        [toggle addTarget:self action:@selector(flowChanged:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 1) {
        NSArray *titles = @[@"单色", @"自定义渐变", @"封面渐变"];
        NSArray *modes = @[@"solid", @"gradient", @"artwork"];
        cell.textLabel.text = titles[(NSUInteger)indexPath.row];
        if ([self.values[@"colorMode"] isEqual:modes[(NSUInteger)indexPath.row]])
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if (indexPath.section == 3) {
        cell.textLabel.text = @[@"水平：左 → 右", @"垂直：上 → 下", @"对角线：左上 → 右下"][(NSUInteger)indexPath.row];
        if ([self.values[@"gradientDirection"] integerValue] == indexPath.row)
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
    }
    return cell;
}
- (BOOL)storeKey:(NSString *)key value:(id)value {
    NSError *error = nil;
    BOOL saved = MRWRStorePreference(key, value, &error);
    [self reloadValues];
    if (!saved) {
        NSLog(@"[MRUWaveColorRebuild] Cannot save %@: %@", key, error);
        if (!self.activePicker || !self.colorWriteErrorShown) {
            self.colorWriteErrorShown = YES;
            UIViewController *presenter = self.presentedViewController ?: self;
            if (![presenter isKindOfClass:UIAlertController.class]) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"设置未保存"
                    message:@"无法写入设置，已保留原来的值。" preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
                [presenter presentViewController:alert animated:YES completion:nil];
            }
        }
    }
    return saved;
}
- (void)enabledChanged:(UISwitch *)sender {
    [self storeKey:@"enabled" value:@(sender.on)];
}
- (void)flowChanged:(UISwitch *)sender {
    [self storeKey:@"flowEnabled" value:@(sender.on)];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [self storeKey:@"colorMode" value:@[@"solid", @"gradient", @"artwork"][(NSUInteger)indexPath.row]];
    } else if (indexPath.section == 3) {
        [self storeKey:@"gradientDirection" value:@(indexPath.row)];
    } else if (indexPath.section == 2) {
        NSArray *keys = @[@"waveColor", @"gradientColor1", @"gradientColor2", @"gradientColor3", @"gradientColor4"];
        self.colorKey = keys[(NSUInteger)indexPath.row];
        self.colorWriteErrorShown = NO;
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.delegate = self;
        picker.supportsAlpha = NO;
        picker.selectedColor = MRWRColorFromHex(self.values[self.colorKey], UIColor.systemBlueColor);
        self.activePicker = picker;
        [self presentViewController:picker animated:YES completion:nil];
    }
}
- (void)savePickerColor:(UIColor *)color {
    if (!self.colorKey || self.updatingPicker) return;
    if (![self storeKey:self.colorKey value:MRWRHexStringFromColor(color)]) {
        self.updatingPicker = YES;
        self.activePicker.selectedColor = MRWRColorFromHex(self.values[self.colorKey], UIColor.systemBlueColor);
        self.updatingPicker = NO;
    }
}
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController {
    [self savePickerColor:viewController.selectedColor];
}
- (void)colorPickerViewController:(UIColorPickerViewController *)viewController
                 didSelectColor:(UIColor *)color continuously:(BOOL)continuously {
    (void)viewController; (void)continuously;
    [self savePickerColor:color];
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    [self savePickerColor:viewController.selectedColor];
    self.colorKey = nil;
    self.activePicker = nil;
}
@end
