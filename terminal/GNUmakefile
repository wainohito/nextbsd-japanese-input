# NextBSD's Terminal (nextbsd/apps-terminal, bb8297f) with NBInputMethod
# support in TerminalView. ../fetch-upstream.sh puts the original in
# upstream/ and the patched copy in src/ (nbime-input-method.patch; apply
# it with patch -p1). It installs in
# ~/Applications, for this user only; remove it to go back.
all install clean::
	$(MAKE) -C src $@ GNUSTEP_INSTALLATION_DOMAIN=USER
all::
	$(MAKE) -C test
patch:
	(diff -u upstream/TerminalView.h src/TerminalView.h; \
	 diff -u upstream/TerminalView.m src/TerminalView.m) \
	 > nbime-input-method.patch || true
