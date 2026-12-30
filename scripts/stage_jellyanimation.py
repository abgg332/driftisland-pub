#!/usr/bin/env python3
"""Stage 用户上传的「控制中心全局果冻弹性动画 2.2」原版二进制 + 设置页 bundle。

100% 保真注入:
  - JellyAnimation.dylib / JellyAnimation.plist -> DynamicLibraries (注入 SpringBoard)
  - JellyAnimationPre.bundle                   -> PreferenceBundles (原版设置控制器/图标)
设置入口不单独装 PreferenceLoader, 而是并入漂流岛「控制中心」页;
偏好域 com.junzai.jellyanimation 与原版完全一致, 已有配置继续生效。
"""
import pathlib, sys, shutil

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'jellyanimation'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)

dylib = tweaks / 'JellyAnimation.dylib'
shutil.copy2(vendor / 'JellyAnimation.dylib', dylib)
dylib.chmod(0o755)
shutil.copy2(vendor / 'JellyAnimation.plist', tweaks / 'JellyAnimation.plist')

bundle = prefs / 'JellyAnimationPre.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'JellyAnimationPre.bundle', bundle)
(bundle / 'JellyAnimationPre').chmod(0o755)

# 不装独立 PreferenceLoader 入口, 避免系统设置根列表重复项
for p in (lib / 'PreferenceLoader/Preferences').glob('JellyAnimationPre*.plist'):
    p.unlink()

print(f'jellyanimation staged: dylib={dylib.stat().st_size}B bundle=OK scheme={scheme}')
