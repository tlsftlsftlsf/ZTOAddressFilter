export THEOS = /Users/tlsf/theos

ARCHS = arm64 arm64e
TARGET := iphone:clang:15.6:15.0
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZTOAddressFilter

ZTOAddressFilter_FILES = Tweak.x ZTOFilterManager.m ZTOConfigUI.m
ZTOAddressFilter_LOGOS_DEFAULT_GENERATOR = internal
ZTOAddressFilter_CFLAGS = -fobjc-arc -fmodules -Wno-unused-function -Wno-deprecated-declarations -Wno-incompatible-pointer-types
ZTOAddressFilter_FRAMEWORKS = Foundation UIKit UserNotifications

include $(THEOS_MAKE_PATH)/tweak.mk

after-stage::
	@echo "[*] Ensuring ad-hoc code signature for $(THEOS_PACKAGE_SCHEME)..."
	find $(THEOS_STAGING_DIR) -name "ZTOAddressFilter.dylib" -exec codesign -f -s - {} +
