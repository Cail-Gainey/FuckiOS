# 独立模块；运行时、数据资源均由本子工程安装，可通过 FI_MODULES 排除。
include $(THEOS)/makefiles/common.mk
SUBPROJECTS = Runtime
include $(THEOS_MAKE_PATH)/aggregate.mk
internal-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/Application Support/FuckiOS/AdFilter"$(ECHO_END)
	$(ECHO_NOTHING)cp -R Resources/. "$(THEOS_STAGING_DIR)/Library/Application Support/FuckiOS/AdFilter/"$(ECHO_END)
	$(ECHO_NOTHING)cp ../../scripts/update_adfilter_rules.py "$(THEOS_STAGING_DIR)/Library/Application Support/FuckiOS/AdFilter/"$(ECHO_END)
