#!/usr/bin/env python3
"""将「骚强动态开关 0.5.26」原版设置页 bundle (SaoqiangSwitchArtPrefs.bundle) 嵌入漂流岛 deb。

3.6.0 起: 全局开关入口直接使用 0.5.26 作者原版控制器 SaoqiangSwitchArtRootListController
(31 款开关款式、预览、缩略图、动效全部原版), 仅按用户要求在打包阶段对 bundle 内
SaoqiangSwitchArtPrefs 二进制做最小的文案裁剪, 不改动任何渲染/逻辑代码:
  - 标题「骚强动态开关」→「全局开关」
  - 删除划线文案: 语言 / ✧ 星瞳 / SWITCH ART / 01 / A LITTLE UNIVERSE, AT YOUR FINGERTIP
    / 一触开合，星河始终流动。 / 三十一套内置主题… / 底部版本与版权
  - 浅色背景由 prefs/DISaoqiangPatch.m 在运行时按视图树处理, 不动任何开关素材

兼容性: bundle 可执行文件是 roothide arm64e (依赖 .jbroot / libroothide)。
  rootless scheme 跳过; 仅 roothide 内嵌。
"""
import pathlib, sys, shutil, subprocess, struct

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

# ---- 0.5.26 原版文案精确裁剪 (仅修改 __cfstring 长度 / 替换标题字符) ----
CFSTRING_OFF = 0x254fc8
CFSTRING_SIZE = 0x4700

UTF16_PATCHES = [
    (0x258b68, '语言', ''),
    (0x258b88, '骚强动态开关', '全局开关'),
    (0x258be8, '✧  星瞳', ''),
    (0x258c48, '一触开合，\n星河始终流动。', ''),
    (0x258c68, '三十一套内置主题，随心切换。\n拇指独立旋转，轨道随开合变换。', ''),
    (0x258f08, '星瞳  ·  骚强动态开关  0.5.26 合并版\n插件自娱自乐，禁止倒卖、商用', ''),
]
CSTRING_KEYS = [b'SWITCH ART / 01', b'A LITTLE UNIVERSE, AT YOUR FINGERTIP']


def cfstr(data, off):
    ptr = struct.unpack_from('<Q', data, off + 0x10)[0] & 0xffffffff
    n = struct.unpack_from('<Q', data, off + 0x18)[0]
    return ptr, n


def patch_prefs_binary(path):
    buf = bytearray(path.read_bytes())

    for off, expected, replacement in UTF16_PATCHES:
        ptr, n = cfstr(buf, off)
        assert 0x23f260 <= ptr < 0x23fa92, 'unexpected ustring ptr at %#x' % off
        cur = bytes(buf[ptr:ptr + n * 2]).decode('utf-16-le')
        if cur == replacement:
            continue  # 幂等
        assert cur == expected, 'cfstring %#x mismatch: %r != %r' % (off, cur, expected)
        if replacement:
            raw = replacement.encode('utf-16-le')
            assert len(raw) <= n * 2, 'replacement too long at %#x' % off
            buf[ptr:ptr + len(raw)] = raw
            buf[ptr + len(raw):ptr + n * 2] = b'\0' * (n * 2 - len(raw))
            struct.pack_into('<Q', buf, off + 0x18, len(replacement))
        else:
            struct.pack_into('<Q', buf, off + 0x18, 0)

    for key in CSTRING_KEYS:
        pos = buf.find(key)
        assert pos > 0, 'cstring %r not found' % key
        # 把指向该 cstring 的 __cfstring 长度清零 (防按 length 读出后续字符)
        cleared = False
        for off in range(CFSTRING_OFF, CFSTRING_OFF + CFSTRING_SIZE, 0x20):
            ptr, n = cfstr(buf, off)
            if ptr == pos and n >= len(key):
                struct.pack_into('<Q', buf, off + 0x18, 0)
                cleared = True
        assert cleared, 'no cfstring reference for %r' % key
        buf[pos] = 0

    path.write_bytes(bytes(buf))
    print('saoqiang_prefs: title -> 全局开关, removed 8 struck-through strings')


patch_prefs_binary(exe)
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
