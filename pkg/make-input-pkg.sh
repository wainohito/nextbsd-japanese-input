#!/bin/sh
# make-input-pkg.sh OUTDIR: build the NextBSD-ja-input package (Japanese
# input: Mozc, and azooKey with Zenzai) on NextBSD, from this tree after
# the build and ./install.sh (servers, bundle, Dock extra, app, libWebKit).
#
# NextBSD's pkg installs only /usr/local and /var from other packages, so
# the files are kept in /usr/local/share/nextbsd-ja-input/root and nbjai
# (post-install) puts them where the system looks for every user's things;
# nothing of NextBSD's is replaced, and pre-deinstall takes them away:
#   /Local/Library/NBIME            engine servers, the libraries they need
#                                   (Swift's runtime), dictionaries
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
# REUSE=DIR takes azooKey (server, its libraries, dictionary, models,
# licenses) from DIR, the root/ of an earlier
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
pver="$ver.$build.$(date +%Y%m%d)${REV:+_$REV}"	# REV=1: again on the same day
top=/tmp/nbjai-stage
share=/usr/local/share/nextbsd-ja-input
rm -rf "$top"; stage=$top$share/root; mkdir -p "$stage"
N=$stage/Local/Library/NBIME
if [ -n "$REUSE" ]; then
	[ -x "$REUSE/Local/Library/NBIME/bin/nbime-azookey" ] || [ -x "$REUSE/Local/Library/NBIME/engines/azookey/nbime-azookey" ] || { echo "no servers in $REUSE" >&2; exit 1; }
	mkdir -p "$stage/Local/Library"
	cp -Rp "$REUSE/Local/Library/NBIME" "$N"
	# anthy was in packages before Mozc took its place.
	rm -rf "$N/bin/nbime-anthy" "$N/engines/anthy" "$N"/lib/libanthy*
	# And bin and lib had azooKey's things before an engine was one folder.
	for f in "$N"/bin/nbime-azookey "$N"/bin/*.bundle "$N"/lib; do
		[ ! -e "$f" ] || mv "$f" "$N/engines/azookey/"
	done
	echo "azooKey: from $REUSE"
else
A=$N/engines/azookey
mkdir -p "$N/bin" "$A/lib" "$A/models" "$N/LICENSES"

# Servers and azooKey's resource bundles (it finds them beside itself).
P=$SRC/server-azookey/.build/out/Products/Release-freebsd-x86_64
install -m 755 "$P/nbime-azookey" "$A/"
cp -R "$P"/*.bundle "$A/"

# The libraries they need from outside the base system: Swift's runtime
# found by its start's LD_LIBRARY_PATH.
for l in $(ldd "$A/nbime-azookey" | awk '$3 ~ /^\// {print $3}' | sort -u); do
	pkg which -q "$l" >/dev/null 2>&1 && continue	# NextBSD's own
	case $l in /lib/*|/usr/lib/*) continue ;; esac
	cp -L "$l" "$A/lib/$(basename "$l")"
	echo "lib: $(basename "$l")"
done
# The sonames the binaries ask for, if a file is named otherwise.
for f in "$A"/lib/*; do
	so=$(readelf -d "$f" | sed -n 's/.*SONAME.*\[\(.*\)\]/\1/p')
	[ -n "$so" ] && [ ! -e "$A/lib/$so" ] && ln -s "$(basename "$f")" "$A/lib/$so"
done

cp -p "$H"/engines/azookey/models/v3.2-*.gguf "$N/engines/azookey/models/"
fi

# Mozc (server-mozc built, and server-mozc/get-mozc.sh run).
install -m 755 "$SRC/nbime-start.sh" "$SRC/nbime-engine.sh" "$N/bin/"
rm -rf "$N/bin/nbime-mozc" "$N/engines/mozc"
cp -R "$SRC/server-mozc/mozc" "$N/engines/mozc"
install -m 755 "$SRC/server-mozc/nbime-mozc" "$N/engines/mozc/"
for e in mozc azookey; do
	install -m 644 "$SRC/server-$e/engine.plist" "$N/engines/$e/"
	install -m 755 "$SRC/server-$e/start" "$N/engines/$e/"
done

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
comment: "Japanese input for NextBSD $ver ($build): Mozc, and azooKey with Zenzai"
desc: <<EOD
Japanese input for every app on the NextBSD desktop: Mozc (the standard
engine) or azooKey with the Zenzai neural model, chosen in Japanese Input (in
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
