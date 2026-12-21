include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FuckiOSClipboardUI

FuckiOSClipboardUI_FILES = \
	Tweak.xm \
	FCPromptViewController.m \
	FCPromptManager.m \
	../Shared/FCConfigStore.m \
	../Shared/FCIPCProtocol.m

FuckiOSClipboardUI_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS)
FuckiOSClipboardUI_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
