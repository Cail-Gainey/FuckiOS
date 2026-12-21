include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FuckiOSClipboardDaemon

FuckiOSClipboardDaemon_FILES = \
	Tweak.xm \
	FCBlockHelper.m \
	FCDaemonIPC.m \
	../Shared/FCConfigStore.m \
	../Shared/FCIPCProtocol.m

FuckiOSClipboardDaemon_CFLAGS = -fobjc-arc -I.. $(FC_SCHEME_CFLAGS)
# Strictly headless frameworks only (NEVER link UIKit into pasted daemon)
FuckiOSClipboardDaemon_FRAMEWORKS = Foundation CoreFoundation Security

include $(THEOS_MAKE_PATH)/tweak.mk
