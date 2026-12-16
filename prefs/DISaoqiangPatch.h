#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 3.2.30: 骚强动态开关设置页定制补丁
   在 SaoqiangSwitchArtPrefs.bundle 被 dlopen、SaoqiangSwitchArtRootListController
   类可用之后调用 installIfNeeded，对原控制器做一次性 swizzle:
     - 删除右上角「语言」按钮 (只保留中文)
     - 页面背景改为浅色
     - 内置主题列表只保留 9 个 (用户划线删除 10 个)
     - 标题「骚强动态开关」改名由 zh-Hans.lproj 本地化覆盖处理
*/
@interface DISaoqiangPatch : NSObject
+ (void)installIfNeeded;
@end

NS_ASSUME_NONNULL_END
