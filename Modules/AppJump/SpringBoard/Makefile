include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FuckiOSAppJump

FuckiOSAppJump_FILES = \
	Tweak.xm \
	AJRequestParser.m \
	AJPromptViewController.m \
	AJPromptManager.m \
	../Shared/AJConfigStore.m \
	../Shared/AJRuleEngine.m

FuckiOSAppJump_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS)
FuckiOSAppJump_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
