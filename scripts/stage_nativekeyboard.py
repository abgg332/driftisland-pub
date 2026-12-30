#!/usr/bin/env python3
"""Stage 用户上传的「NativeKeyboardSkin Fixed 1.3.5-14」原版文件。

100% 保真原则: zip 内为作者编译好的 fat(arm64/arm64e) 二进制(无源码), 不重写 hook、不重写设置页:
  - NativeKeyboardSkin.dylib / .plist + NKSLayoutGuard.dylib / .plist -> DynamicLibraries (com.apple.UIKit)
  - NativeKeyboardSkinPrefs.bundle (NKSRootListController 原版界面) -> PreferenceBundles
  - Application Support/NativeKeyboardSkin/templates (configs + images) -> Library/Application Support/NativeKeyboardSkin

两个 dylib 同时带 /var/jb 与 @loader_path/.jbroot 两套路径, rootless / roothide 均可加载。
不安装 PreferenceLoader 独立入口 com.charlie.nativekeyboardskinprefs.plist —— 避免系统设置根列表重复项,
设置入口由漂流岛主页「全局水印」后的「原生键盘」承载。
"""
import pathlib, sys, shutil

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'nativekeyboard'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
appsupport = lib / 'Application Support/NativeKeyboardSkin'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)
appsupport.mkdir(parents=True, exist_ok=True)

for name in ('NativeKeyboardSkin', 'NKSLayoutGuard'):
    dylib = tweaks / (name + '.dylib')
    shutil.copy2(vendor / (name + '.dylib'), dylib)
    dylib.chmod(0o755)
    shutil.copy2(vendor / (name + '.plist'), tweaks / (name + '.plist'))

bundle = prefs / 'NativeKeyboardSkinPrefs.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'NativeKeyboardSkinPrefs.bundle', bundle)
(bundle / 'NativeKeyboardSkinPrefs').chmod(0o755)

templates = appsupport / 'templates'
if templates.exists():
    shutil.rmtree(templates)
shutil.copytree(vendor / 'Application Support/NativeKeyboardSkin/templates', templates)

# 不装独立 PreferenceLoader 入口, 防止系统设置里出现重复项
for p in (lib / 'PreferenceLoader/Preferences').glob('com.charlie.nativekeyboardskinprefs*.plist'):
    p.unlink()

print(f'nativekeyboard staged: dylibs=2 bundle=OK templates={len(list(templates.rglob("*")))} scheme={scheme}')
