# JapaneseInput.app: NBInputMethod's settings (engine, Zenzai, input,
# Dock). Installed in ~/Applications, where the Dock's Japanese Input
# extra finds it for its "日本語入力の設定…" item.
GNUSTEP_INSTALLATION_DOMAIN ?= USER
include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = JapaneseInput
JapaneseInput_OBJC_FILES = main.m JIController.m JICatalog.m Shared.m
JapaneseInput_LANGUAGES = English Japanese
JapaneseInput_LOCALIZED_RESOURCE_FILES = Localizable.strings
# With the other settings apps in the SYSTEM domain (apps-settings'
# Shared/Preferences.make).
ifeq ($(GNUSTEP_INSTALLATION_DOMAIN), SYSTEM)
JapaneseInput_INSTALL_DIR = $(GNUSTEP_APPS)/Preferences
endif
JapaneseInput_RESOURCE_FILES = Resources/JapaneseInput.png
JapaneseInput_APPLICATION_ICON = JapaneseInput.png
ADDITIONAL_OBJCFLAGS += -I../shared -fobjc-arc -Wall -Wno-unused-parameter

include $(GNUSTEP_MAKEFILES)/application.make
