# 运行时依赖公共偏好层，不依赖其他功能模块。
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = FuckiOSNotiFilter
FuckiOSNotiFilter_FILES = Tweak.xm NFRuntime.m NFBulletinParser.m \
 ../Shared/NFConfigStore.m ../Shared/NFRuleEngine.m
FuckiOSNotiFilter_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS)
FuckiOSNotiFilter_FRAMEWORKS = Foundation CoreFoundation UserNotifications
include $(THEOS_MAKE_PATH)/tweak.mk
