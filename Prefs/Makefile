# 所有模块的设置代码链接到同一个 PreferenceBundle。
include $(THEOS)/makefiles/common.mk
BUNDLE_NAME = FuckiOSPrefs
FuckiOSPrefs_FILES = FIRootListController.m
ifeq ($(FI_HAS_CLIPBOARD),1)
FuckiOSPrefs_FILES += $(wildcard ../Modules/Clipboard/Settings/*.m) \
 ../Modules/Clipboard/Shared/FCConfigStore.m ../Modules/Clipboard/Shared/FCIPCProtocol.m
endif
ifeq ($(FI_HAS_APPJUMP),1)
FuckiOSPrefs_FILES += $(wildcard ../Modules/AppJump/Settings/*.m) \
 ../Modules/AppJump/Shared/AJConfigStore.m
endif
ifeq ($(FI_HAS_NOTIFILTER),1)
FuckiOSPrefs_FILES += $(wildcard ../Modules/NotiFilter/Settings/*.m) \
 ../Modules/NotiFilter/Shared/NFConfigStore.m ../Modules/NotiFilter/Shared/NFRuleEngine.m
endif
ifeq ($(FI_HAS_ADFILTER),1)
FuckiOSPrefs_FILES += $(wildcard ../Modules/AdFilter/Settings/*.m) \
 ../Modules/AdFilter/Shared/AFRuleEngine.m ../Modules/AdFilter/Shared/AFConfigStore.m
endif
ifeq ($(FI_HAS_DYNAMIC),1)
FuckiOSPrefs_FILES += $(wildcard ../Modules/Dynamic/Settings/*.m) \
 ../Modules/Dynamic/Shared/DNConfigStore.m ../Modules/Dynamic/Shared/DNState.m
endif
FuckiOSPrefs_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS) -DFI_HAS_CLIPBOARD=$(FI_HAS_CLIPBOARD) -DFI_HAS_APPJUMP=$(FI_HAS_APPJUMP) -DFI_HAS_NOTIFILTER=$(FI_HAS_NOTIFILTER) -DFI_HAS_ADFILTER=$(FI_HAS_ADFILTER) -DFI_HAS_DYNAMIC=$(FI_HAS_DYNAMIC)
FuckiOSPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore
FuckiOSPrefs_PRIVATE_FRAMEWORKS = Preferences
FuckiOSPrefs_INSTALL_PATH = /Library/PreferenceBundles
include $(THEOS_MAKE_PATH)/bundle.mk
internal-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences"$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/FuckiOSPrefs.plist"$(ECHO_END)
