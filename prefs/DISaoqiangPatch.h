#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 3.5.6: 0.5.26 原版全局开关设置页外观定制
   在 SaoqiangSwitchArtPrefs.bundle 被 dlopen、SaoqiangSwitchArtRootListController
   类可用之后调用 installIfNeeded，对原控制器做一次性处理:
     - 阻止右上角「语言」按钮重建
     - 标题「全局开关」、浅色模式背景 (由 applyAppearance: 在 push 后调用)
   划线文案由 scripts/stage_saoqiang_prefs.py 在打包阶段从 bundle 二进制裁剪;
   不改动任何主题款式、预览渲染与动效设置。
*/
@interface DISaoqiangPatch : NSObject
+ (void)installIfNeeded;
+ (void)applyAppearance:(id)vc;
@end

NS_ASSUME_NONNULL_END
