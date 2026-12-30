#!/usr/bin/env python3
"""Stage 用户上传的「KBBeautify 1.33」微信键盘美化原版文件。

100% 保真原则: zip 内为作者编译好的二进制(无源码), 不重写 hook、不重写设置页:
  - KBBeautify.dylib / KBBeautify.plist -> DynamicLibraries (Filter: com.apple.UIKit)
  - KBBeautifyPrefs.bundle (KBCompactRootController 原版界面) -> PreferenceBundles

dylib 同时带 /var/jb 与 @loader_path/.jbroot 两套路径, rootless / roothide 均可加载。
不安装 PreferenceLoader 独立入口 KBBeautify.plist —— 避免系统设置根列表重复项,
设置入口由漂流岛主页「原生键盘」后的「微信键盘」承载。
"""
import pathlib, sys, shutil, subprocess, plistlib

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'wechatkeyboard'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)

dylib = tweaks / 'KBBeautify.dylib'
shutil.copy2(vendor / 'KBBeautify.dylib', dylib)
dylib.chmod(0o755)
shutil.copy2(vendor / 'KBBeautify.plist', tweaks / 'KBBeautify.plist')

bundle = prefs / 'KBBeautifyPrefs.bundle'
if bundle.exists():
    shutil.rmtree(bundle)
shutil.copytree(vendor / 'KBBeautifyPrefs.bundle', bundle)
pref_bin = bundle / 'KBBeautifyPrefs'
pref_bin.chmod(0o755)

# 3.3.7: 设置页顶部新增「总开关」(KBPluginEnabled, 默认开启, 关闭后总开关门控把该域所有布尔
# 开关压成 false, 微信键盘所有功能全部关闭)。只改 Root.plist 数据, 不涉及二进制签名。
root_plist = bundle / 'Root.plist'
with open(root_plist, 'rb') as f:
    root_data = plistlib.load(f)
items = root_data.get('items', [])
if not any(isinstance(it, dict) and it.get('key') == 'KBPluginEnabled' for it in items):
    switch_item = {
        'cell': 'PSSwitchCell',
        'default': True,
        'defaults': 'com.yourname.kbbeautify',
        'key': 'KBPluginEnabled',
        'label': '启用插件',
        'PostNotification': 'com.yourname.kbbeautify/reload',
    }
    group_item = {
        'cell': 'PSGroupCell',
        'label': '总开关',
        'footerText': '关闭后微信键盘下的所有美化功能全部关闭。',
    }
    items = [group_item, switch_item] + items
    root_data['items'] = items
    with open(root_plist, 'wb') as f:
        plistlib.dump(root_data, f, fmt=plistlib.FMT_BINARY, sort_keys=False)
    print('wechatkeyboard Root.plist added master switch KBPluginEnabled')
else:
    print('wechatkeyboard Root.plist already has KBPluginEnabled')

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
