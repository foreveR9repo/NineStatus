export THEOS_PACKAGE_SCHEME = rootless
export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:16.0

# Utilisé par `make do` / `make install` uniquement
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = NineStatus

NineStatus_FILES = Tweak.x RSBSafety.m RSBBarView.m RSBSignal.m RSBLogger.m
NineStatus_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter
NineStatus_FRAMEWORKS = UIKit CoreGraphics CoreFoundation CoreTelephony Network

include $(THEOS_MAKE_PATH)/tweak.mk
