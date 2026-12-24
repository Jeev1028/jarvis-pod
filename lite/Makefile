export TARGET = iphone:clang:11.4:10.0
export ARCHS = armv7

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = JarvisLite

JarvisLite_FILES = src/main.m src/AppDelegate.m src/LiteViewController.m
JarvisLite_FRAMEWORKS = UIKit Foundation CoreGraphics AVFoundation WebKit
JarvisLite_CFLAGS = -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/application.mk
