include $(GNUSTEP_MAKEFILES)/common.make
TOOL_NAME = nbimetest docktest enginestest switchtest catalogtest turnontest mkicon webimetest
nbimetest_OBJC_FILES = nbimetest.m
nbimetest_TOOL_LIBS = -lgnustep-gui
docktest_OBJC_FILES = docktest.m
docktest_TOOL_LIBS = -lgnustep-gui
enginestest_OBJC_FILES = enginestest.m
enginestest_TOOL_LIBS = -lgnustep-gui
catalogtest_OBJC_FILES = catalogtest.m catalogtestCatalog.m turnontestShared.m
switchtest_OBJC_FILES = switchtest.m turnontestShared.m
turnontest_OBJC_FILES = turnontest.m turnontestShared.m
mkicon_OBJC_FILES = mkicon.m
webimetest_OBJC_FILES = webimetest.m
webimetest_TOOL_LIBS = -lWebKit -lgnustep-gui
mkicon_TOOL_LIBS = -lgnustep-gui
ADDITIONAL_OBJCFLAGS += -I../shared -I../settings -fobjc-arc
include $(GNUSTEP_MAKEFILES)/tool.make
