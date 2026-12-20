#!/usr/bin/env python3
"""Stage 用户上传的「通知特效」原版二进制 (xc.lzsxcl.dynamic) 嵌入漂流岛 deb。

100% 保真原则: 不重写 hook、不重写设置项, 直接内嵌作者编译好的
  - xc.lzsxcl.dynamic.dylib  (注入 SpringBoard, 气泡/倒计时/火焰/写轮眼特效 + 岛类名放行)
  - xc.lzsxcl.dynamicPrefs.bundle (原版设置页: o2DynamicRootListController + 自定义 o2 cell)

rootless 兼容: 原 dylib 的 LC_LOAD_DYLIB 指向 roothide 的
  @loader_path/.jbroot/usr/lib/libsubstrate.dylib
rootless 设备没有 .jbroot, 这里做「等长补零」替换成 /var/jb/usr/lib/libsubstrate.dylib
(两个 fat slice 都替换, 不改 load command 结构, 签名随后用 ldid 重签)。
roothide scheme 保持原样即可。
"""
import pathlib, sys, shutil, hashlib, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
vendor = root / 'noticefx'

# 完整性校验: 防止 vendor 被篡改
manifest = {}
for line in (vendor / 'SHA256-original.txt').read_text().splitlines():
    h, n = line.split(None, 1)
    manifest[n.strip()] = h
for n in ['xc.lzsxcl.dynamic.dylib', 'xc.lzsxcl.dynamic.plist', 'xc.lzsxcl.dynamicPrefs.plist']:
    assert hashlib.sha256((vendor / n).read_bytes()).hexdigest() == manifest[n], n + ' vendor modified'

lib = stage / 'Library'
tweaks = lib / 'MobileSubstrate/DynamicLibraries'
prefs = lib / 'PreferenceBundles'
tweaks.mkdir(parents=True, exist_ok=True)
prefs.mkdir(parents=True, exist_ok=True)

dylib = tweaks / 'xc.lzsxcl.dynamic.dylib'
shutil.copy2(vendor / 'xc.lzsxcl.dynamic.dylib', dylib)
shutil.copy2(vendor / 'xc.lzsxcl.dynamic.plist', tweaks / 'xc.lzsxcl.dynamic.plist')
shutil.copytree(vendor / 'xc.lzsxcl.dynamicPrefs.bundle',
                prefs / 'xc.lzsxcl.dynamicPrefs.bundle', dirs_exist_ok=True)
# 3.2.4: 不再装原包 PreferenceLoader plist —— 否则「越狱插件」列表会多出一个
# 名为 dynamic 的独立设置入口。设置页仅由漂流岛内的「灵动通知」通过
# DiLoadNotifyFXBundle 手动 load 本 bundle 后进入。
# 同时删掉 bundle 内旧式 entry.plist(里面同样带 label=dynamic, 避免被插件管理器扫出)。
prefs_loader = lib / 'PreferenceLoader/Preferences'
stale_plist = prefs_loader / 'xc.lzsxcl.dynamicPrefs.plist'
if stale_plist.exists():
    stale_plist.unlink()
bundle_entry = prefs / 'xc.lzsxcl.dynamicPrefs.bundle/entry.plist'
if bundle_entry.exists():
    bundle_entry.unlink()
print('noticefx: standalone preference entry removed (3.2.4)')

# 3.2.14: 写轮眼序列帧路径改到统一素材目录 /var/mobile/灵动岛/帧率素材
# (原版写死在 /var/mobile/Library/Preferences/naruto/narytomaxpro 目录下放 1.png..360.png)
NARUTO_OLD = b'/var/mobile/Library/Preferences/naruto/narytomaxpro'
NARUTO_NEW = '/var/mobile/灵动岛/帧率素材'.encode('utf-8')
data = dylib.read_bytes()
cnt = data.count(NARUTO_OLD)
assert cnt >= 1, 'naruto path not found in noticefx dylib'
assert len(NARUTO_NEW) <= len(NARUTO_OLD)
dylib.write_bytes(data.replace(NARUTO_OLD, NARUTO_NEW + b'\0' * (len(NARUTO_OLD) - len(NARUTO_NEW))))
print(f'noticefx: naruto path patched -> /var/mobile/灵动岛/帧率素材 ({cnt} slices)')

OLD = b'@loader_path/.jbroot/usr/lib/libsubstrate.dylib'
NEW = b'/var/jb/usr/lib/libsubstrate.dylib'
if scheme != 'roothide':
    data = dylib.read_bytes()
    cnt = data.count(OLD)
    assert cnt == 2, f'expected 2 fat slices with libsubstrate dep, got {cnt}'
    new_pad = NEW + b'\0' * (len(OLD) - len(NEW))
    dylib.write_bytes(data.replace(OLD, new_pad))
    print(f'noticefx: rootless libsubstrate dep patched ({cnt} slices)')
else:
    print('noticefx: roothide, keep .jbroot dep as-is')

# 重签 (patch 破坏了原签名)
if shutil.which('ldid'):
    subprocess.run(['ldid', '-S', str(dylib)], check=True)
    print('noticefx: ldid re-signed')
else:
    print('noticefx: WARNING no ldid, skipping re-sign')

print(f'noticefx staged: dylib={dylib.stat().st_size}B, scheme={scheme}')
