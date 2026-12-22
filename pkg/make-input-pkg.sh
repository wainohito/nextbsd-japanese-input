#!/bin/sh
# make-input-pkg.sh OUTDIR: build the NextBSD-ja-input package (Japanese
# input: azooKey with Zenzai, and anthy) on NextBSD, from this tree after
# the build and ./install.sh (servers, bundle, Dock extra, app, libWebKit).
#
# NextBSD's pkg installs only /usr/local and /var from other packages, so
# the files are kept in /usr/local/share/nextbsd-ja-input/root and nbjai
# (post-install) puts them where the system looks for every user's things;
# nothing of NextBSD's is replaced, and pre-deinstall takes them away:
#   /Local/Library/NBIME            engine servers, the libraries they need
#                                   (Swift's runtime, anthy), dictionaries
#                                   and the Zenzai models
#   /Local/Library/Bundles          NBInputMethod.bundle, the IME in apps
#   /Local/Library/DockExtras       JapaneseInput.dockextra
#   /Local/Applications             JapaneseInput.app, its settings
#   /Local/Library/Libraries        libWebKit.so, WebKit's GNUstep layer
#                                   with the IME bridge (web pages)
#   /System/Library/Preferences/GlobalDefaults/NBInputMethod.plist
#                                   loads the IME in every app
# Each user's learning and dictionary stay in ~/Library/NBIME.
# The bundle and libWebKit use the desktop's private interfaces, so the
# package installs only on the NextBSD build it was made on.
#
# REUSE=DIR takes /Local/Library/NBIME (servers, their libraries,
# dictionaries, models, licenses) from DIR, the root/ of an earlier
# NextBSD-ja-input package, instead of from the build trees: they don't
# depend on the desktop's build, only the GNUstep parts are built again.
# libWebKit is left out when ~/Library/Libraries has none (NextBSD 27.1
# has no WebKit of its own; Browser comes from Software).
set -e
out=${1:-$HOME}
here=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$here/.." && pwd)
H=$HOME/Library/NBIME
SV=/System/Library/CoreServices/SystemVersion.plist
key() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$SV"; }
ver=$(key ProductVersion); build=$(key ProductBuildVersion)
name=NextBSD-ja-input
pver="$ver.$build.$(date +%Y%m%d)"
top=/tmp/nbjai-stage
share=/usr/local/share/nextbsd-ja-input
rm -rf "$top"; stage=$top$share/root; mkdir -p "$stage"
N=$stage/Local/Library/NBIME
if [ -n "$REUSE" ]; then
	[ -x "$REUSE/Local/Library/NBIME/bin/nbime-azookey" ] || { echo "no servers in $REUSE" >&2; exit 1; }
	mkdir -p "$stage/Local/Library"
	cp -Rp "$REUSE/Local/Library/NBIME" "$N"
	echo "servers, dictionaries, models: from $REUSE"
else
mkdir -p "$N/bin" "$N/lib" "$N/engines/anthy" "$N/engines/azookey/models" "$N/LICENSES"

# Servers and azooKey's resource bundles (it finds them beside itself).
P=$SRC/server-azookey/.build/out/Products/Release-freebsd-x86_64
install -m 755 "$P/nbime-azookey" "$SRC/server-anthy/nbime-anthy" "$SRC/nbime-start.sh" "$N/bin/"
cp -R "$P"/*.bundle "$N/bin/"

# The libraries they need from outside the base system: Swift's runtime
# and anthy, found by nbime-start.sh's LD_LIBRARY_PATH.
for l in $(ldd "$N/bin/nbime-azookey" "$N/bin/nbime-anthy" | awk '$3 ~ /^\// {print $3}' | sort -u); do
	pkg which -q "$l" >/dev/null 2>&1 && continue	# NextBSD's own
	case $l in /lib/*|/usr/lib/*) continue ;; esac
	cp -L "$l" "$N/lib/$(basename "$l")"
	echo "lib: $(basename "$l")"
done
# The sonames the binaries ask for, if a file is named otherwise.
for f in "$N"/lib/*; do
	so=$(readelf -d "$f" | sed -n 's/.*SONAME.*\[\(.*\)\]/\1/p')
	[ -n "$so" ] && [ ! -e "$N/lib/$so" ] && ln -s "$(basename "$f")" "$N/lib/$so"
done

# anthy's dictionary and a configuration naming where it is now.
cp -R "$H/engines/anthy/share" "$N/engines/anthy/"
sed "s|^prefix .*|prefix /Local/Library/NBIME/engines/anthy|" \
    "$H/engines/anthy/anthy-unicode.conf" > "$N/engines/anthy/anthy-unicode.conf"
cp -p "$H"/engines/azookey/models/v3.2-*.gguf "$N/engines/azookey/models/"
fi

# GNUstep parts, from the build trees.
mkdir -p "$stage/Local/Library/Bundles" "$stage/Local/Library/DockExtras" \
    "$stage/Local/Applications" "$stage/Local/Library/Libraries"
cp -R "$SRC/frontend/NBInputMethod.bundle" "$stage/Local/Library/Bundles/"
cp -R "$SRC/dockextra/JapaneseInput.dockextra" "$stage/Local/Library/DockExtras/"
cp -R "$SRC/settings/JapaneseInput.app" "$stage/Local/Applications/"
W=$stage/Local/Library/Libraries
if [ -f "$HOME/Library/Libraries/libWebKit.so.0.0.1" ]; then
	cp -p "$HOME/Library/Libraries/libWebKit.so.0.0.1" "$W/"
	ln -s libWebKit.so.0.0.1 "$W/libWebKit.so.0"
	ln -s libWebKit.so.0 "$W/libWebKit.so"
	inweb="text in web pages (WebKit) and in Terminal"
else
	rmdir "$W"
	inweb="text in Terminal"
	echo "libWebKit: none here, left out"
fi

G=$stage/System/Library/Preferences/GlobalDefaults
mkdir -p "$G"
cp "$here/NBInputMethod.plist" "$G/"

# Licenses (with REUSE, they came with the servers).
L=$N/LICENSES
cp "$here/input-LICENSES.txt" "$L/README"
if [ -z "$REUSE" ]; then
cp "$SRC/../AzooKeyKanaKanjiConverter/LICENSE" "$L/azooKey-MIT.txt"
cp "$HOME/opt/swift-root/usr/local/share/licenses/swift6-"*/LICENSE "$L/Swift-Apache-2.0.txt"
for c in "$SRC"/server-azookey/.build/checkouts/*; do
	for f in "$c"/LICENSE*; do [ -f "$f" ] && cp "$f" "$L/$(basename "$c")-$(basename "$f")"; done
done
fi

find "$stage" -name '._*' -delete
echo "$ver $build" > "$top$share/build"
install -m 755 "$here/nbjai" "$top$share/nbjai"

( cd "$top" && find . ! -type d | sed 's|^\.||' ) > /tmp/nbjai-plist
( cd "$top" && find ".$share" -type d | sed 's|^\.|@dir |' | sort -r ) >> /tmp/nbjai-plist

cat > /tmp/nbjai-manifest <<EOF
name: "$name"
version: "$pver"
origin: "nextbsd/ja-input"
comment: "Japanese input for NextBSD $ver ($build): azooKey with Zenzai, and anthy"
desc: <<EOD
Japanese input for every app on the NextBSD desktop: azooKey (with the
Zenzai neural model) or anthy, chosen in Japanese Input (in
/Local/Applications) or from the Dock's Japanese Input item. Includes
$inweb (with NextBSD-ja's Terminal).

Switch with Ctrl+Space, or tap left Command for English and right
Command for kana. Log out and in again after installing.

Each user's learning and own words are kept in ~/Library/NBIME.
Licenses are in /Local/Library/NBIME/LICENSES. The files are kept in
$share/root and put in place by "nbjai apply"
when the package is installed; "nbjai remove" takes them away.
EOD
maintainer: "wainohito"
www: "https://github.com/wainohito/nextbsd-japanese-input"
prefix: "/"
categories: [ "japanese" ]
deps: {
  NextBSD-ja: { origin: "nextbsd/ja-localization" }
}
scripts: {
  pre-install: <<EOS
SV=/System/Library/CoreServices/SystemVersion.plist
key() { sed -n "/<key>\$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "\$SV"; }
if [ "\$(key ProductVersion) \$(key ProductBuildVersion)" != "$ver $build" ]; then
  echo "NextBSD-ja-input is for NextBSD $ver build $build; this is \$(key ProductVersion) build \$(key ProductBuildVersion)." >&2
  exit 1
fi
EOS
  post-install: "$share/nbjai apply"
  pre-deinstall: "$share/nbjai remove"
}
EOF
mkdir -p "$out"
pkg create -M /tmp/nbjai-manifest -p /tmp/nbjai-plist -r "$top" -o "$out"
ls -la "$out/$name-$pver.pkg"
