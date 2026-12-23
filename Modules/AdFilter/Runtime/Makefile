# 只在第三方 UIKit App 中生效，不向 SpringBoard 或网络守护进程注入。
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = FuckiOSAdFilter
FuckiOSAdFilter_FILES = Tweak.m AFBlockingProtocol.m AFSDKHooks.m ../Shared/AFRuleEngine.m ../Shared/AFConfigStore.m
FuckiOSAdFilter_CFLAGS = -fobjc-arc -I../../.. $(FC_SCHEME_CFLAGS)
FuckiOSAdFilter_FRAMEWORKS = Foundation CoreFoundation
FuckiOSAdFilter_LIBRARIES = substrate
include $(THEOS_MAKE_PATH)/tweak.mk
