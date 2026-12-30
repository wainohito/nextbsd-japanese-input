# ~/Library unless GNUSTEP_INSTALLATION_DOMAIN says otherwise (nextbsd-desktop
# builds it for SYSTEM).
GNUSTEP_INSTALLATION_DOMAIN ?= USER
include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = NBInputMethod
BUNDLE_EXTENSION = .bundle
BUNDLE_INSTALL_DIR = $(GNUSTEP_LIBRARY)/Bundles

NBInputMethod_OBJC_FILES = \
	NBIMLoader.m \
	NBInputManager.m \
	NBRomaji.m \
	NBEngineClient.m \
	NBCandidatePanel.m \
	NBLearning.m \
	NBLiveConverter.m \
	Shared.m

NBInputMethod_PRINCIPAL_CLASS = NBIMLoader
NBInputMethod_BUNDLE_LIBS = -lgnustep-gui -lgnustep-base

ADDITIONAL_OBJCFLAGS += -I../shared -fobjc-arc -Wall -Wno-unused-function

include $(GNUSTEP_MAKEFILES)/bundle.make
