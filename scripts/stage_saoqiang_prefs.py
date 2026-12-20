#!/usr/bin/env python3
"""将「骚强动态开关」原版设置页 bundle (SaoqiangSwitchArtPrefs.bundle) 嵌入漂流岛 deb。

目的: 让漂流岛设置页里的「全局开关」入口点进去就是图二那个完整设置界面
  (内容主题 / 启用插件 / LIVE PREVIEW 预览 / 内置主题 / 自定义素材 / 持续动态 /
   拇指旋转 / 旋转速度), 100% 用作者原版控制器 SaoqiangSwitchArtRootListController。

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
