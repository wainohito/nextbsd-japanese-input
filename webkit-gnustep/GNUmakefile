# libWebKit.so, NextBSD's GNUstep layer over WPE WebKit (nextbsd/WebKit,
# branch gnustep, Source/WebKit/UIProcess/API/wpe/gnustep), built on its
# own against the installed WPE WebKit, with NBInputMethod support in
# WebView. ../fetch-upstream.sh puts the original in upstream/ and the
# patched copy in src/ (nbime-input-method.patch). It installs in
# ~/Library/Libraries, which comes before /System/Library/Libraries in the
# session's LD_LIBRARY_PATH, so it replaces the system's for this user
# only; remove it to go back.
GNUSTEP_INSTALLATION_DOMAIN = USER
include $(GNUSTEP_MAKEFILES)/common.make

LIBRARY_NAME = libWebKit
libWebKit_OBJC_FILES = \
	src/GSWebRunLoop.m src/GSWebBackForwardList.m src/GSWebDataSource.m \
	src/GSWebDownload.m src/GSWebFrame.m src/GSWebPreferences.m src/WebView.m
libWebKit_INCLUDE_DIRS = -Isrc
WPE_PKGS = wpe-webkit-2.0 wpe-platform-2.0 wpe-platform-headless-2.0 xkbcommon
ADDITIONAL_OBJCFLAGS += $(shell pkg-config --cflags $(WPE_PKGS)) -Wno-deprecated-declarations
libWebKit_LIBRARIES_DEPEND_UPON = $(shell pkg-config --libs $(WPE_PKGS)) -lgnustep-gui -lgnustep-base
# No headers: applications build against the system's.
libWebKit_HEADER_FILES =

include $(GNUSTEP_MAKEFILES)/library.make
