TARGET := iphone:clang:16.5:16.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DriftIsland DIWidgetHide DIAudio DIMasterGate
DriftIsland_FILES = Tweak.mm DIAlbumMask.mm DIRecordingFrames364.mm DIWaveColor370.mm particles/ParticleEffect.mm
DriftIsland_CFLAGS = -fobjc-arc -std=c++17 -I$(THEOS_PROJECT_DIR)/particles

DriftIsland_FRAMEWORKS = UIKit Foundation AVFoundation CoreMedia CoreFoundation MediaPlayer QuartzCore ImageIO
DriftIsland_LDFLAGS = -F$(THEOS_VENDOR_LIBRARY_PATH) -framework CydiaSubstrate
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
DriftIsland_CFLAGS += -DTHEOS_PACKAGE_SCHEME_ROOTHIDE=1
DriftIsland_LIBRARIES += roothide
endif

# 2.9.19: 组件隐藏(移植 RemoveWidgetBackground 1.7) —— 单独一个 dylib,
# 只注入 SpringBoard / chronod / WidgetRenderer, 与灵动岛那套互不干扰。
DIWidgetHide_FILES = DIWidgetHide.mm
DIWidgetHide_CFLAGS = -fobjc-arc
DIWidgetHide_FRAMEWORKS = UIKit Foundation
DIWidgetHide_LDFLAGS = -F$(THEOS_VENDOR_LIBRARY_PATH) -framework CydiaSubstrate

# 3.3.7: 原生键盘/微信键盘 总开关门控 —— 拦截两个插件偏好域读取, 总开关关闭时所有布尔开关压成 false。
DIMasterGate_FILES = mastergate/DIMasterGate.mm
DIMasterGate_CFLAGS = -fobjc-arc -std=c++17
DIMasterGate_FRAMEWORKS = Foundation UIKit CoreFoundation
DIMasterGate_LDFLAGS = -F$(THEOS_VENDOR_LIBRARY_PATH) -framework CydiaSubstrate

# 3.0.45: 音频能量采样端 —— 只注入 mediaserverd, hook AudioUnitRender 算 RMS,
# 本机 socket 推给 SpringBoard 侧做专辑律动/粒子。不动音频数据, 卸载即还原。
DIAudio_FILES = DIAudio.mm
DIAudio_CFLAGS = -fobjc-arc
DIAudio_FRAMEWORKS = Foundation AudioToolbox
DIAudio_LDFLAGS = -F$(THEOS_VENDOR_LIBRARY_PATH) -framework CydiaSubstrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs touchviz
include $(THEOS_MAKE_PATH)/aggregate.mk

after-stage::
	@python3 scripts/stage_recordeyex.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.4: 内嵌用户原版「通知特效」(xc.lzsxcl.dynamic) —— 生效逻辑/设置项 100% 保真"
	@python3 scripts/stage_noticefx.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 覆盖注入 Filter (SpringBoard + MediaRemoteUI + 组件隐藏)"
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@cp DriftIsland.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DriftIsland.plist"
	@cp DIWidgetHide.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DIWidgetHide.plist"
	@cp DIAudio.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DIAudio.plist"
	@echo "==> 3.3.7: 总开关门控 DIMasterGate —— 原生键盘/微信键盘总开关关闭时所有功能彻底停用"
	@cp DIMasterGate.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DIMasterGate.plist"
	@chmod 755 "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DIMasterGate.dylib" 2>/dev/null || true
	@echo "==> 3.0.3 捆绑原生播放器 (0.3.20 原版二进制 + 启动自禁用两条指令补丁; 保留 rootless/roothide 双 rpath)"
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/Application Support/NativePlayerOriginal/"
	@cp np/NativePlayerOriginal.dylib np/NativePlayerOriginal.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@cp np/NPROriginalRuntime.dylib np/NPROriginalRuntime3x2B.dylib np/NPROriginalLayout.dylib np/NPROriginalLayout3x2B.dylib np/extraction-manifest.json "$(THEOS_STAGING_DIR)/Library/Application Support/NativePlayerOriginal/"
	@chmod 755 "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/NativePlayerOriginal.dylib" "$(THEOS_STAGING_DIR)/Library/Application Support/NativePlayerOriginal/"*.dylib
	@echo "==> 重签打过启动补丁的 NativePlayerOriginal.dylib"
	@if command -v ldid >/dev/null 2>&1; then \
		ldid -S "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/NativePlayerOriginal.dylib" && echo "ldid OK"; \
	else echo "警告: 没有 ldid, 跳过重签"; fi
	@echo "==> 校验 rpath (rootless /var/jb + roothide .jbroot 必须都在)"
	@grep -aq "/var/jb/Library/Frameworks" "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/NativePlayerOriginal.dylib" \
		&& echo "rpath rootless OK" || (echo "rpath 缺失 /var/jb" && exit 1)
	@echo "==> 生成合并版 postinst (初始化播放器偏好域 com.local.playerexact: Enabled + ActivationVersion)"
	@mkdir -p "$(THEOS_STAGING_DIR)/DEBIAN"
	@printf '#!/bin/sh\nset -e\nif [ "$$1" = "configure" ]; then\n  echo "==> 3.2.91: 全局水印Pro 音效目录初始化"\n  (killall -9 mediaserverd 2>/dev/null || true)\n  WRP=""\n  if [ -d "/var/jb/var/mobile" ]; then WRP="/var/jb"; fi\n  mkdir -p "$$WRP/var/mobile/Library/blqjsySounds"\n  chmod 777 "$$WRP/var/mobile/Library/blqjsySounds"\n  chmod 777 "$$WRP/var/mobile/Library/blqjsySounds/"* 2>/dev/null || true\n  (killall -9 MediaRemoteUI 2>/dev/null || true); (killall -9 MediaRemoteUIService 2>/dev/null || true)\n  rm -f -- /var/mobile/Library/Logs/NativePlayerOriginal-0.3.1.log\n  P=/var/mobile/Library/Preferences/com.local.playerexact\n  for D in /var/jb/usr/bin/defaults /usr/bin/defaults; do\n    if [ -x "$$D" ]; then\n      "$$D" write "$$P" Enabled -bool true >/dev/null 2>&1 || true\n      "$$D" write "$$P" ActivationVersion -string 0.3.1 >/dev/null 2>&1 || true\n      "$$D" delete "$$P" StartupPendingVersion >/dev/null 2>&1 || true\n      "$$D" delete "$$P" StartupPendingToken >/dev/null 2>&1 || true\n      break\n    fi\n  done\n  chown mobile:mobile "$$P.plist" 2>/dev/null || true\n  chmod 644 "$$P.plist" 2>/dev/null || true\n  echo "==> 3.2.56 全局开关默认关闭 (com.saoqiang.switchart enabled=false)"\n  SQ=/var/mobile/Library/Preferences/com.saoqiang.switchart\n  for D in /var/jb/usr/bin/defaults /usr/bin/defaults; do\n    if [ -x "$$D" ]; then\n      "$$D" write "$$SQ" enabled -bool false >/dev/null 2>&1 || true\n      "$$D" write "$$SQ" animate -bool true >/dev/null 2>&1 || true\n      "$$D" write "$$SQ" rotate -bool true >/dev/null 2>&1 || true\n      break\n    fi\n  done\n  chown mobile:mobile "$$SQ.plist" 2>/dev/null || true\n  chmod 644 "$$SQ.plist" 2>/dev/null || true\n  echo "==> 3.2.29: 只删骚强开关在系统设置根列表的独立入口 plist(保留内嵌的图二设置页 bundle + dylib 动画)"\n  for P in /Library/PreferenceLoader/Preferences/SaoqiangSwitchArtPrefs.plist /var/jb/Library/PreferenceLoader/Preferences/SaoqiangSwitchArtPrefs.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/SaoqiangSwitchArtPrefs.plist /var/mobile/Library/PreferenceLoader/Preferences/SaoqiangSwitchArtPrefs.plist; do\n    rm -f "$$P"\n  done\n  for PD in /Library/PreferenceLoader/Preferences /var/jb/Library/PreferenceLoader/Preferences /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences /var/mobile/Library/PreferenceLoader/Preferences; do\n    [ -d "$$PD" ] || continue\n    for f in "$$PD"/*.plist; do\n      [ -f "$$f" ] || continue\n      if grep -qa "SaoqiangSwitchArt" "$$f" 2>/dev/null; then rm -f "$$f"; fi\n    done\n  done\n  echo "==> 清理原版通知特效的独立插件入口(3.2.4: 仅保留漂流岛内『灵动通知』设置页)"\n  for F in /Library/PreferenceLoader/Preferences/xc.lzsxcl.dynamicPrefs.plist /var/jb/Library/PreferenceLoader/Preferences/xc.lzsxcl.dynamicPrefs.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/xc.lzsxcl.dynamicPrefs.plist /var/mobile/Library/PreferenceLoader/Preferences/xc.lzsxcl.dynamicPrefs.plist; do\n    rm -f "$$F"\n  done\n  for E in /Library/PreferenceBundles/xc.lzsxcl.dynamicPrefs.bundle/entry.plist /var/jb/Library/PreferenceBundles/xc.lzsxcl.dynamicPrefs.bundle/entry.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceBundles/xc.lzsxcl.dynamicPrefs.bundle/entry.plist; do\n    rm -f "$$E"\n  done\n  echo "==> 3.3: 清理原生键盘皮肤的独立插件入口(仅保留漂流岛内『原生键盘』设置页)"\n  for F in /Library/PreferenceLoader/Preferences/com.charlie.nativekeyboardskinprefs.plist /var/jb/Library/PreferenceLoader/Preferences/com.charlie.nativekeyboardskinprefs.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/com.charlie.nativekeyboardskinprefs.plist /var/mobile/Library/PreferenceLoader/Preferences/com.charlie.nativekeyboardskinprefs.plist; do\n    rm -f "$$F"\n  done\n  echo "==> 3.3.1: 清理果冻弹性动画的独立插件入口(设置已并入漂流岛『控制中心』页)"\n  for F in /Library/PreferenceLoader/Preferences/JellyAnimationPre.plist /var/jb/Library/PreferenceLoader/Preferences/JellyAnimationPre.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/JellyAnimationPre.plist /var/mobile/Library/PreferenceLoader/Preferences/JellyAnimationPre.plist; do\n    rm -f "$$F"\n  done\n  echo "==> 3.5.0: 清理 3.4.1~3.4.5 遗留的 Payload 载荷与门控状态文件"\n  find /var/containers/Bundle/Application -maxdepth 9 -name "KBBeautifyPayload.dylib*" -delete 2>/dev/null || true\n  rm -f /var/mobile/灵动岛/kbgate /var/tmp/com.abgg332.driftisland.kbgate /var/mobile/Library/Preferences/com.abgg332.driftisland.kbgate.txt 2>/dev/null || true\n  echo "==> 3.5.0: 隐根 jbroot 链接(键盘美化 1.34 依赖 @loader_path/.jbroot)"\n  JBROOT="$$(jbroot / 2>/dev/null)" || JBROOT=""\n  [ -n "$$JBROOT" ] && [ -d "$$JBROOT" ] || JBROOT=""\n  if [ -n "$$JBROOT" ]; then\n    for D in "$$JBROOT/Library/PreferenceBundles/KBBeautifyPrefs.bundle" "$$JBROOT/Library/MobileSubstrate/DynamicLibraries"; do\n      [ -d "$$D" ] || continue\n      LINK="$$D/.jbroot"\n      [ "$$LINK" -ef "$$JBROOT" ] && continue\n      [ -L "$$LINK" ] && rm -f -- "$$LINK"\n      [ -e "$$LINK" ] && continue\n      ln -s -- "$$JBROOT" "$$LINK" 2>/dev/null || true\n    done\n  fi\n  echo "==> 3.3.6: 清理微信键盘美化的独立插件入口(仅保留漂流岛内『微信键盘』设置页)"\n  for F in /Library/PreferenceLoader/Preferences/KBBeautify.plist /var/jb/Library/PreferenceLoader/Preferences/KBBeautify.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/KBBeautify.plist /var/mobile/Library/PreferenceLoader/Preferences/KBBeautify.plist; do\n    rm -f "$$F"\n  done\n  echo "==> 清理残留的录屏轨迹入口注册项"\n  CANON=""\n  for C in /var/jb/Library/PreferenceLoader/Preferences/driftisland.plist /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences/driftisland.plist /Library/PreferenceLoader/Preferences/driftisland.plist /var/mobile/Library/PreferenceLoader/Preferences/driftisland.plist; do\n    [ -f "$$C" ] || continue\n    if grep -qa "DIPrefsController" "$$C" 2>/dev/null; then CANON="$$C"; break; fi\n  done\n  for PD in /Library/PreferenceLoader/Preferences /var/jb/Library/PreferenceLoader/Preferences /var/containers/Bundle/Application/.jbroot-*/Library/PreferenceLoader/Preferences /var/mobile/Library/PreferenceLoader/Preferences; do\n    [ -d "$$PD" ] || continue\n    for f in "$$PD"/*.plist; do\n      [ -f "$$f" ] || continue\n      grep -qa "DIRecordingTrailPage" "$$f" 2>/dev/null || continue\n      if [ "$${f##*/}" = "driftisland.plist" ] && [ -n "$$CANON" ]; then\n        cp "$$CANON" "$$f"\n      else\n        rm -f "$$f"\n      fi\n    done\n  done\nfi\nexit 0\n' > "$(THEOS_STAGING_DIR)/DEBIAN/postinst"
	@chmod 755 "$(THEOS_STAGING_DIR)/DEBIAN/postinst"
	@echo "==> 3.1.74: 内嵌清风岛原版星空粒子层 (DynamiclslandCustomMade.dylib, 显示逻辑原封不动)"
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@cp qingfeng/DynamiclslandCustomMade.dylib qingfeng/DynamiclslandCustomMade.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@chmod 755 "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DynamiclslandCustomMade.dylib"
	@if command -v ldid >/dev/null 2>&1; then \
		ldid -S "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/DynamiclslandCustomMade.dylib" && echo "清风岛 ldid OK"; \
	else echo "警告: 没有 ldid, 清风岛跳过重签"; fi
	@echo "==> 3.2.27: 内嵌用户原版「骚强动态开关」(SaoqiangSwitchArt.dylib, hook UISwitch 全局动画, 默认启用; 仅 roothide)"
	@python3 scripts/stage_saoqiang.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.2.29: 内嵌骚强原版设置页 bundle(SaoqiangSwitchArtPrefs.bundle, 全局开关入口点进去即图二完整界面; 仅 roothide)"
	@python3 scripts/stage_saoqiang_prefs.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.2.91: 内嵌用户原版「全局水印Pro 4.1.7」(blqjsy.dylib + 原版设置页 + 音效), 入口见主页「全局水印」"
	@python3 scripts/stage_watermark.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.3: 内嵌用户原版「原生键盘皮肤 Fixed 1.3.5-14」(2 dylib + 原版设置页 + 模板素材), 入口见主页「原生键盘」"
	@python3 scripts/stage_nativekeyboard.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.5.0: 内嵌用户源码编译的「键盘美化 1.34 隐根」完整版(KBBeautify.dylib + 原版设置页, 自带 kbMasterEnabled 总开关), 入口见主页「微信键盘」"
	@python3 scripts/stage_wechatkeyboard.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
	@echo "==> 3.3.1: 内嵌用户原版「控制中心全局果冻弹性动画 2.2」(JellyAnimation.dylib + 原版设置页), 设置并入「控制中心」页"
	@python3 scripts/stage_jellyanimation.py "$(THEOS_STAGING_DIR)" "$(THEOS_PACKAGE_SCHEME)"
