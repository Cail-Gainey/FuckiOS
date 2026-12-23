# 合集只打一个 deb，模块可以通过 FI_MODULES 排除。
export THEOS_PACKAGE_SCHEME ?= rootless
export TARGET = iphone:clang:16.5:15.0
export ARCHS = arm64 arm64e
export INSTALL_TARGET_PROCESSES = SpringBoard pasted Preferences
export FI_MODULES ?= Clipboard AppJump NotiFilter AdFilter Dynamic
export FI_HAS_CLIPBOARD = $(if $(filter Clipboard,$(FI_MODULES)),1,0)
export FI_HAS_APPJUMP = $(if $(filter AppJump,$(FI_MODULES)),1,0)
export FI_HAS_NOTIFILTER = $(if $(filter NotiFilter,$(FI_MODULES)),1,0)
export FI_HAS_ADFILTER = $(if $(filter AdFilter,$(FI_MODULES)),1,0)
export FI_HAS_DYNAMIC = $(if $(filter Dynamic,$(FI_MODULES)),1,0)
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
export FC_SCHEME_CFLAGS = -DFC_SCHEME_ROOTHIDE=1
else
export FC_SCHEME_CFLAGS = -DFC_SCHEME_ROOTLESS=1
endif
include $(THEOS)/makefiles/common.mk
SUBPROJECTS = $(addprefix Modules/,$(FI_MODULES)) Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

after-stage::
ifeq ($(_THEOS_FINAL_PACKAGE),$(_THEOS_TRUE))
	$(ECHO_NOTHING)$(THEOS_BIN_PATH)/convert_xml_plist.sh -D "$(THEOS_STAGING_DIR)"$(ECHO_END)
endif
	$(ECHO_NOTHING)set -e; \
	for name in FuckiOSClipboardDaemon.dylib FuckiOSClipboardUI.dylib FuckiOSAppJump.dylib FuckiOSNotiFilter.dylib FuckiOSAdFilter.dylib FuckiOSDynamic.dylib FuckiOSPrefs; do \
		find "$(THEOS_STAGING_DIR)" -type f -name "$$name" -exec codesign -f -s - -i "com.gainey.fuckios.$$name" {} \;; \
	done$(ECHO_END)
