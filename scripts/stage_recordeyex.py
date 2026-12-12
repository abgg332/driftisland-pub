#!/usr/bin/env python3
"""Stage original RecordEyeX runtime/resources without a duplicate top-level entry."""
import pathlib,sys,shutil,hashlib,json
root=pathlib.Path(__file__).resolve().parents[1]
stage=pathlib.Path(sys.argv[1]); scheme=sys.argv[2] if len(sys.argv)>2 else ''
vendor=root/'recordeyex'
manifest=json.loads((vendor/'SHA256-original.json').read_text())
for name,want in manifest.items():
 assert hashlib.sha256((vendor/name).read_bytes()).hexdigest()==want, name+' vendor modified'
# Theos stage uses unprefixed /Library; package schemes relocate the stage later.
lib=stage/'Library'; tweaks=lib/'MobileSubstrate/DynamicLibraries'; prefs=lib/'PreferenceBundles'
tweaks.mkdir(parents=True,exist_ok=True);prefs.mkdir(parents=True,exist_ok=True)
for name in ['RecordEyeX.dylib','RecordEyeX.plist']:shutil.copy2(vendor/name,tweaks/name)
shutil.copytree(vendor/'RecordEyeXPrefs.bundle',prefs/'RecordEyeXPrefs.bundle',dirs_exist_ok=True)
print('RecordEyeX original runtime + preference bundle staged; scheme='+scheme)
