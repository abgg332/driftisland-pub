#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

/* 3.2.44 —— 全局开关新增的三套自绘动态款式。
   主题索引沿用引擎 19 套内置主题里已被 3.2.32.1 从菜单删掉的空位：
   1=黑胶唱片, 3=离子漩涡, 4=双环轨道。
   渲染层由本文件的 DIGSStyleRenderer 系列实现，设置页预览与系统开关共用同一套绘制。 */
#define kDIGSThemeVinyl 1
#define kDIGSThemeIon   3
#define kDIGSThemeOrbit 4

#ifdef __cplusplus
extern "C" {
#endif
BOOL DIGSIsCustomTheme(NSInteger theme);
Class DIGSRendererClassForTheme(NSInteger theme);
#ifdef __cplusplus
}
#endif

@interface DIGSStyleRenderer : NSObject
@property (nonatomic, strong, readonly) CALayer *root;
@property (nonatomic, assign, readonly) NSInteger theme;
@property (nonatomic, assign, readonly) BOOL isOn;
- (instancetype)initWithTheme:(NSInteger)theme;
- (void)layoutWithSize:(CGSize)size;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
- (void)setInteractiveProgress:(CGFloat)progress;
- (void)remove;
@end

/* 设置页卡片里的实时预览控件：轻点切换 / 左右拖动，行为与原版 SaoqiangSwitchArtPrefsPreview 对齐 */
@interface DIGSStylePreview : UIControl
@property (nonatomic, assign, readonly) NSInteger theme;
@property (nonatomic, assign, readonly) BOOL isOn;
- (instancetype)initWithFrame:(CGRect)frame theme:(NSInteger)theme;
- (void)setTheme:(NSInteger)theme;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end
