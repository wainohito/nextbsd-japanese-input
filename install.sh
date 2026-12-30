#!/bin/sh
# Installs NBInputMethod for the current user from the build trees:
#   ~/Library/NBIME/bin          nbime-start.sh, nbime-engine.sh
#   ~/Library/NBIME/engines      the conversion engines
#   ~/Library/Bundles            NBInputMethod.bundle (the IME in apps)
#   ~/Library/DockExtras         JapaneseInput.dockextra (the Dock's panel)
#   ~/Applications               JapaneseInput.app (the settings)
#   ~/Library/Libraries          libWebKit.so (Browser.app's pages)
# and enables the IME in every app (NSGlobalDomain GSAppKitUserBundles).
# Build first: make -C server-mozc; server-mozc/get-mozc.sh; and, for
# azooKey, server-azookey/build.sh.
# terminal/ and webkit-gnustep/ need their NextBSD sources: fetch-upstream.sh
# gets them (run here when they are missing).
set -e
cd "$(dirname "$0")"
[ -d terminal/src ] && [ -d webkit-gnustep/src ] || ./fetch-upstream.sh
N=$HOME/Library/NBIME/bin
mkdir -p "$N"
rm -f "$N/nbime-anthy"
install -m 755 nbime-start.sh nbime-engine.sh "$N/"
# Each engine is a folder (ENGINES.md).
D=$HOME/Library/NBIME/engines
P=server-azookey/.build/out/Products/Release-freebsd-x86_64
mkdir -p "$D"
rm -rf "$D/mozc"
cp -R server-mozc/mozc "$D/mozc"
install -m 755 server-mozc/nbime-mozc "$D/mozc/"
if [ -x server-shunti/nbime-shunti ]; then
	rm -rf "$D/shunti"
	cp -R server-shunti/shunti "$D/shunti"
	install -m 755 server-shunti/nbime-shunti "$D/shunti/"
fi
if [ -x $P/nbime-azookey ]; then
	mkdir -p "$D/azookey"
	install -m 755 $P/nbime-azookey "$D/azookey/"
	# It finds its dictionary in resource bundles beside the binary.
	for b in $P/*.bundle; do
		[ -d "$b" ] || continue
		rm -rf "$D/azookey/$(basename $b)"
		cp -R "$b" "$D/azookey/"
	done
fi
for e in mozc shunti azookey; do
	[ -x "$D/$e/nbime-$e" ] || continue
	install -m 644 "server-$e/engine.plist" "$D/$e/"
	install -m 755 "server-$e/start" "$D/$e/"
done
export GNUSTEP_CONFIG_FILE=${GNUSTEP_CONFIG_FILE:-/var/run/loginwindow/GNUstep/GNUstep.conf}
. /System/Library/Makefiles/GNUstep.sh
# webkit-gnustep: WebKit.framework's GNUstep layer with the input method
# bridge, so web pages in Browser.app take Japanese (see README).
# terminal: Terminal.app with input method support, in ~/Applications.
for d in frontend dockextra settings webkit-gnustep terminal; do
	gmake -C $d >/dev/null && gmake -C $d install >/dev/null
	echo "$d: installed"
done
echo "engines: installed in $D"

# Every app of this user loads the IME (NSGlobalDomain), except those in
# the ExcludedApps setting; an app's own GSAppKitUserBundles would hide
# the global one, so ours go. Apps pick it up when they next start.
B=$HOME/Library/Bundles/NBInputMethod.bundle
cur=$(defaults read NSGlobalDomain GSAppKitUserBundles 2>/dev/null | tr -d '\n' | sed -n 's/^NSGlobalDomain GSAppKitUserBundles //p' || true)
case "$cur" in
*NBInputMethod.bundle*) ;;
""|"'()'"|"()") defaults write NSGlobalDomain GSAppKitUserBundles "(\"$B\")" ;;
*) echo "NSGlobalDomain GSAppKitUserBundles is already $cur: add $B to it by hand" ;;
esac
for app in TextEdit Browser; do
	case "$(defaults read $app GSAppKitUserBundles 2>/dev/null)" in
	*NBInputMethod.bundle*) defaults delete $app GSAppKitUserBundles ;;
	esac
done
echo "enabled in every app (NSGlobalDomain GSAppKitUserBundles)"

# The Dock's Terminal: ours. (Dock.plist.nbime-bak is the one before.)
DP=$HOME/Library/Preferences/Dock.plist
if grep -q '/System/Applications/Terminal.app' "$DP" 2>/dev/null; then
	cp "$DP" "$DP.nbime-bak"
	sed -i '' "s,/System/Applications/Terminal.app,$HOME/Applications/Terminal.app," "$DP"
	echo "Dock: Terminal is $HOME/Applications/Terminal.app from the next login"
fi

# GNUstep takes file names (and every C string) as Latin-1 unless told
# otherwise, whatever LANG says, so a Japanese file name fails (Workspace
# can't rename to one). loginwindow applies ~/.login_conf (login.conf(5),
# setusercontext LOGIN_SETALL): set UTF-8 there for the next login.
LC=$HOME/.login_conf
if ! grep -q GNUSTEP_STRING_ENCODING "$LC" 2>/dev/null; then
	if [ -e "$LC" ]; then
		echo "add :setenv=GNUSTEP_STRING_ENCODING=NSUTF8StringEncoding: to the me: entry in $LC"
	else
		printf 'me:\\\n\t:setenv=GNUSTEP_STRING_ENCODING=NSUTF8StringEncoding:\n' > "$LC"
		echo "$LC: GNUstep strings in UTF-8 from the next login"
	fi
fi
