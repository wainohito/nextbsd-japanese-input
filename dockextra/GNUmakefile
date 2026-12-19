# JapaneseInput.dockextra: NBInputMethod's mode and engine in the Dock.
# Installs into ~/Library/DockExtras; the Dock loads it at its next start.
include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = JapaneseInput
BUNDLE_EXTENSION = .dockextra
BUNDLE_INSTALL_DIR = $(GNUSTEP_USER_LIBRARY)/DockExtras
JapaneseInput_PRINCIPAL_CLASS = NBDockExtra
JapaneseInput_OBJC_FILES = NBDockExtra.m Shared.m
JapaneseInput_BUNDLE_LIBS = -lgnustep-gui -lgnustep-base
ADDITIONAL_OBJCFLAGS += -I../shared -fobjc-arc

include $(GNUSTEP_MAKEFILES)/bundle.make
