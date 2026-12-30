#!/usr/bin/env python3
"""Stage 用户上传的「全局水印Pro 4.1.7」原版二进制 + 设置页 + 音效素材。

100% 保真原则: zip 内为作者编译好的二进制(无源码), 不重写 hook、不重写设置页:
  - blqjsy.dylib / blqjsy.plist  -> DynamicLibraries (注入 com.apple.springboard)
  - blqjsyPrefs.bundle           -> PreferenceBundles (BinglanRootListController 原版界面)
  - blqjsySounds/*.caf           -> var/mobile/Library/blqjsySounds

dylib 同时带 /var/jb 与 @loader_path/.jbroot 两套 rpath, rootless / roothide 均可加载。
不安装 PreferenceLoader 独立入口 blqjsyPrefs.plist —— 系统设置根列表不出现重复项,
设置入口由漂流岛主页「全局开关」后的「全局水印」承载。
"""
import pathlib, sys, shutil, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'watermark'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)

dylib = tweaks / 'blqjsy.dylib'
shutil.copy2(vendor / 'blqjsy.dylib', dylib)
dylib.chmod(0o755)
shutil.copy2(vendor / 'blqjsy.plist', tweaks / 'blqjsy.plist')

bundle = prefs / 'blqjsyPrefs.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'blqjsyPrefs.bundle', bundle)
pref_bin = bundle / 'blqjsyPrefs'
pref_bin.chmod(0o755)

# 3.3.3: 删文字补丁改过二进制字节, 必须重签代码签名, 否则系统 dyld 加载
# blqjsyPrefs.bundle 时签名校验失败直接闪退(3.3/3.4/3.3.1 的根因)。
ldid = shutil.which('ldid') or '/usr/local/bin/ldid'
if not pathlib.Path(ldid).is_file():
    raise SystemExit('全局水印重签失败: 找不到 ldid, 拒绝打包未签名的 blqjsyPrefs')
subprocess.check_call([ldid, '-S', str(pref_bin)])
print('watermark blqjsyPrefs re-signed with ldid -S')

sounds = stage / 'var/mobile/Library/blqjsySounds'
sounds.mkdir(parents=True, exist_ok=True)
for caf in (vendor / 'blqjsySounds').glob('*.caf'):
    shutil.copy2(caf, sounds / caf.name)
    (sounds / caf.name).chmod(0o777)

# 不装独立 PreferenceLoader 入口, 防止系统设置里出现重复项
for p in (lib / 'PreferenceLoader/Preferences').glob('blqjsy*.plist'):
    p.unlink()

print(f'watermark staged: dylib={dylib.stat().st_size}B bundle=OK sounds={len(list(sounds.glob("*.caf")))} scheme={scheme}')
