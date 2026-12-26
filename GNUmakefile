# The GNUstep parts of the input method: the input method in apps
# (NBInputMethod.bundle), its Dock extra and its settings app. The
# conversion engines are built and packaged separately (server-anthy,
# server-azookey, pkg); without them these parts stay out of the way.
#
#   gmake && gmake install                       ~/Library, ~/Applications
#   gmake install GNUSTEP_INSTALLATION_DOMAIN=SYSTEM DESTDIR=...
include $(GNUSTEP_MAKEFILES)/common.make

SUBPROJECTS = frontend dockextra settings

include $(GNUSTEP_MAKEFILES)/aggregate.make
