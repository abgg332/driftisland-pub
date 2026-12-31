#!/usr/bin/env python3
"""Stage 用户提供的「键盘美化 1.34 隐根」完整版（100% 保真移植）。

直接安装作者源码编译好的原版文件，不重写 hook、不注入总开关卡片、不改名载荷：
  - KBBeautify.dylib / KBBeautify.plist -> DynamicLibraries (Filter: com.apple.UIKit)
  - KBBeautifyPrefs.bundle (含原版 Root.plist / kbMasterEnabled 总开关) -> PreferenceBundles
  - 不安装 PreferenceLoader 独立入口 KBBeautify.plist，设置入口由漂流岛主页「微信键盘」承载。

1.34 隐根版自带 kbMasterEnabled 总开关（关闭后皮肤与全部美化不生效、恢复原生键盘、即时生效），
因此 DIMasterGate 不再对微信键盘做任何拦截。
"""
import pathlib, sys, shutil, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'wechatkeyboard'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)

# 1.34 原版按 Substrate Filter 正常注入；总开关由 dylib 内置 kbMasterEnabled 控制
for name in ('KBBeautify.dylib', 'KBBeautify.plist'):
    p = tweaks / name
    shutil.copy2(vendor / name, p)
    p.chmod(0o755 if name.endswith('.dylib') else 0o644)

# 清掉 3.4.1~3.4.5 遗留的 Payload 命名
for name in ('KBBeautifyPayload.dylib', 'KBBeautifyPayload.dylib.off'):
    old = tweaks / name
    if old.exists():
        old.unlink()

bundle = prefs / 'KBBeautifyPrefs.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'KBBeautifyPrefs.bundle', bundle)
pref_bin = bundle / 'KBBeautifyPrefs'
pref_bin.chmod(0o755)

ldid = shutil.which('ldid') or '/usr/local/bin/ldid'
if not pathlib.Path(ldid).is_file():
    raise SystemExit('微信键盘重签失败: 找不到 ldid, 拒绝打包未签名的 KBBeautifyPrefs')
subprocess.check_call([ldid, '-S', str(pref_bin)])
print('wechatkeyboard 1.34 KBBeautifyPrefs re-signed with ldid -S')

# 不装独立 PreferenceLoader 入口, 防止系统设置里出现重复项
for p in (lib / 'PreferenceLoader/Preferences').glob('KBBeautify*.plist'):
    p.unlink()

print(f'wechatkeyboard 1.34 staged: dylib=OK plist=OK bundle=OK scheme={scheme}')
