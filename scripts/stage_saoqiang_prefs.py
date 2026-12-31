#!/usr/bin/env python3
"""将「骚强动态开关」原版设置页 bundle (SaoqiangSwitchArtPrefs.bundle) 嵌入漂流岛 deb。

目的: 仅提供 0.5.26 合并版预览渲染类 SaoqiangSwitchArtPrefsPreview, 供漂流岛
  原来的浅色「全局开关」页 (DISaoqiangGlobalSwitchPage) 渲染实时预览与主题缩略图。
  3.5.2 起入口不再指向作者深色控制器 SaoqiangSwitchArtRootListController,
  因此深色背景 / 语言按钮 / 星瞳文案 / 0.5.26 新增设置项均不会出现。

做法: 与通知特效 bundle 一致 —— 原样装入 Library/PreferenceBundles, 不装
  PreferenceLoader 独立入口 (系统设置根列表仍不出现「骚强动态开关」)。

兼容性: bundle 可执行文件是 roothide arm64e (依赖 .jbroot / libroothide)。
  rootless scheme 跳过; 仅 roothide 内嵌。
"""
import pathlib, sys, shutil, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'saoqiang' / 'SaoqiangSwitchArtPrefs.bundle'

if scheme != 'roothide':
    print('saoqiang_prefs: scheme=%s, skip roothide-only prefs bundle' % scheme)
    sys.exit(0)

dest = stage / 'Library/PreferenceBundles/SaoqiangSwitchArtPrefs.bundle'
if dest.exists():
    shutil.rmtree(dest)
shutil.copytree(vendor, dest)

exe = dest / 'SaoqiangSwitchArtPrefs'
exe.chmod(0o755)
if shutil.which('ldid'):
    subprocess.run(['ldid', '-S', str(exe)], check=True)
    print('saoqiang_prefs: ldid re-signed')
else:
    print('saoqiang_prefs: WARNING no ldid, keep original signature')

# 明确不装 PreferenceLoader 独立入口 (防残留/兜底)
for p in (stage / 'Library/PreferenceLoader/Preferences').glob('Saoqiang*.plist'):
    p.unlink()
print('saoqiang_prefs staged: %s' % dest)
