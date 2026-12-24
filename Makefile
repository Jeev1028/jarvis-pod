export TARGET = iphone:clang:10.3:10.0
export ARCHS = armv7

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = JarvisPlayer

JarvisPlayer_FILES = src/main.m src/AppDelegate.m src/PlayerViewController.m src/AudioEngine.m src/Library.m src/HttpServer.m
JarvisPlayer_FRAMEWORKS = UIKit Foundation CoreGraphics AVFoundation MediaPlayer WebKit
JarvisPlayer_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
# no-container lets the app read /var/mobile/Documents/Music (see entitlements.plist; delete the line to stay sandboxed)
JarvisPlayer_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
