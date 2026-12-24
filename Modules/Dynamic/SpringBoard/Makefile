# 自定义窗口显示通知，不依赖系统灵动岛内部视图结构。
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = FuckiOSDynamic
FuckiOSDynamic_FILES = Tweak.xm DNRuntime.m DNOverlay.m DNPrivate.m \
 ../Shared/DNState.m ../Shared/DNConfigStore.m
FuckiOSDynamic_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS)
FuckiOSDynamic_FRAMEWORKS = Foundation CoreFoundation UIKit QuartzCore CoreGraphics
include $(THEOS_MAKE_PATH)/tweak.mk
