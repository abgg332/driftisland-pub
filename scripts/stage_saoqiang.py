#!/usr/bin/env python3
"""Stage 用户上传的「骚强动态开关」0.5.26 合并隐根版原版二进制嵌入漂流岛 deb。

3.5.2 只接入开关款式素材: 不替换漂流岛原来的浅色设置界面, 仅内嵌作者编译好的
新款开关引擎, 让原来的「全局开关」页里能选到并渲染 0.5.26 的新开关款式。
  - SaoqiangSwitchArt.dylib / .plist  (hook 系统 UISwitch, 含新款开关动画素材)
  - PengSwitchCore.dylib / .plist     (新款素材中的 PengSwitch 渲染核心, 隐根 dep)

关键事实 (来自反汇编):
  * 2.5MB 动画素材 zlib 内嵌在 __const, 运行时解压, 不依赖外部图片文件。
  * 偏好域 com.saoqiang.switchart, 键 enabled (默认关)。由 postinst 写 enabled=true 默认启用。
  * jbroot() 只用于把两个 /var/mobile/... 绝对路径做 roothide 转换。

兼容性: 这是 roothide 专用 dylib (LC_LOAD 指向 @loader_path/.jbroot/..., 且 import
  libroothide 的 jbroot 符号)。rootless 环境既没有 .jbroot 也没有 libroothide,
  强行内嵌会加载失败甚至安全模式。因此:
    - roothide scheme: 原样内嵌 + ldid 重签。
    - rootless scheme: 跳过内嵌 (不把 roothide 专用二进制塞进 rootless 包)。

独立入口: 原包带 PreferenceLoader 入口 + prefs bundle。这里只内嵌 dylib + filter,
  不装 PreferenceLoader plist / prefs bundle —— 设置完全由漂流岛内「全局开关」页承载。
"""
import pathlib, sys, shutil, hashlib, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'saoqiang'

# 完整性校验: 防止 vendor 被篡改
manifest = {}
for line in (vendor / 'SHA256-original.txt').read_text().splitlines():
    h, n = line.split(None, 1)
    manifest[n.strip()] = h
FILES = ['SaoqiangSwitchArt.dylib', 'SaoqiangSwitchArt.plist',
         'PengSwitchCore.dylib', 'PengSwitchCore.plist']
for n in FILES:
    got = hashlib.sha256((vendor / n).read_bytes()).hexdigest()
    assert got == manifest[n], n + ' vendor modified (got ' + got + ')'

# rootless 不内嵌 roothide 专用 dylib
if scheme != 'roothide':
    print('saoqiang: scheme=%s, skip roothide-only dylib (not embedded in rootless package)' % scheme)
    sys.exit(0)

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
tweaks.mkdir(parents=True, exist_ok=True)

for n in FILES:
    p = tweaks / n
    shutil.copy2(vendor / n, p)
    p.chmod(0o755 if n.endswith('.dylib') else 0o644)

# 不装原包 PreferenceLoader 入口 —— 由漂流岛「全局开关」页承载设置
for p in [lib / 'PreferenceLoader/Preferences/SaoqiangSwitchArtPrefs.plist']:
    if p.exists():
        p.unlink()
print('saoqiang: embedded 2 dylibs + 2 filters, no standalone preference entry')

# 重签 (roothide 原样保留 .jbroot 依赖, 仅做 ldid 伪签保证可加载)
if shutil.which('ldid'):
    for n in FILES:
        if n.endswith('.dylib'):
            subprocess.run(['ldid', '-S', str(tweaks / n)], check=True)
    print('saoqiang: ldid re-signed')
else:
    print('saoqiang: WARNING no ldid, keep original signature')

print('saoqiang staged: 0.5.26 merged, scheme=%s' % scheme)
