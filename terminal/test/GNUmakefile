# termimetest: Terminal's view (from ../src) with NBInputMethod.
include $(GNUSTEP_MAKEFILES)/common.make
TOOL_NAME = termimetest
SRC = ../src
termimetest_OBJC_FILES = termimetest.m $(SRC)/TerminalView.m $(SRC)/TerminalPreferences.m \
	$(SRC)/TerminalWallpaper.m $(SRC)/Terminal/TerminalParser_VT100.m
termimetest_C_FILES = $(SRC)/TerminalProcess.c
termimetest_INCLUDE_DIRS = -I$(SRC)
termimetest_CFLAGS = -std=c99
termimetest_TOOL_LIBS = -lgnustep-gui
include $(GNUSTEP_MAKEFILES)/tool.make
