#!/usr/bin/env python3
"""Stage 用户上传的「KBBeautify 1.33」微信键盘美化原版文件。

100% 保真原则: zip 内为作者编译好的二进制(无源码), 不重写 hook、不重写设置页:
  - KBBeautify.dylib / KBBeautify.plist -> DynamicLibraries (Filter: com.apple.UIKit)
  - KBBeautifyPrefs.bundle (KBCompactRootController 原版界面) -> PreferenceBundles

dylib 同时带 /var/jb 与 @loader_path/.jbroot 两套路径, rootless / roothide 均可加载。
不安装 PreferenceLoader 独立入口 KBBeautify.plist —— 避免系统设置根列表重复项,
设置入口由漂流岛主页「原生键盘」后的「微信键盘」承载。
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

# 3.4.1: 不再让 Substrate 按 Filter 自动加载 (关闭总开关时无法撤销已安装的 hook)。
# 改名为 KBBeautifyPayload.dylib 且不安装 KBBeautify.plist, 由 DIMasterGate 在进程内按
# 总开关状态 dlopen —— 开=加载(100% 原版), 关=完全不加载(等于没装这个插件)。
dylib = tweaks / 'KBBeautifyPayload.dylib'
shutil.copy2(vendor / 'KBBeautify.dylib', dylib)
dylib.chmod(0o755)
old_plist = tweaks / 'KBBeautify.plist'
if old_plist.exists():
    old_plist.unlink()

bundle = prefs / 'KBBeautifyPrefs.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'KBBeautifyPrefs.bundle', bundle)
pref_bin = bundle / 'KBBeautifyPrefs'
pref_bin.chmod(0o755)

# 3.3.6: 删「by-🐯 / 1.32」文字改过二进制字节, 必须重签代码签名, 否则系统 dyld
# 加载 bundle 时签名校验失败直接闪退(同全局水印 blqjsyPrefs 的教训)。
ldid = shutil.which('ldid') or '/usr/local/bin/ldid'
if not pathlib.Path(ldid).is_file():
    raise SystemExit('微信键盘重签失败: 找不到 ldid, 拒绝打包未签名的 KBBeautifyPrefs')
subprocess.check_call([ldid, '-S', str(pref_bin)])
print('wechatkeyboard KBBeautifyPrefs re-signed with ldid -S')

# 不装独立 PreferenceLoader 入口, 防止系统设置里出现重复项
for p in (lib / 'PreferenceLoader/Preferences').glob('KBBeautify*.plist'):
    p.unlink()

print(f'wechatkeyboard staged: dylib=OK bundle=OK scheme={scheme}')
