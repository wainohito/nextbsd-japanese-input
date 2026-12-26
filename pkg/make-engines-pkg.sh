#!/bin/sh
# make-engines-pkg.sh NBIMEDIR OUTDIR: package the conversion engines alone,
# for a NextBSD desktop that has the GNUstep parts (nextbsd-desktop builds
# them from this repository). NBIMEDIR is an NBIME folder as
# make-input-pkg.sh fills it: bin, lib, engines, LICENSES.
#
# Everything goes to /usr/local/lib/nbime, where NextBSD's pkg lets other
# packages install, so there are no scripts to put files in place. Nothing
# here depends on the desktop's build. The IME, its Dock extra and its
# settings find the folder by themselves (NBIMEProgramDir).
set -e
src=${1:?NBIMEDIR} out=${2:-$HOME}
here=$(cd "$(dirname "$0")/.." && pwd)
name=nbime-engines
ver=${VERSION:-0.1.$(date +%Y%m%d)}
dst=/usr/local/lib/nbime
top=$(mktemp -d /tmp/nbime-engines.XXXXXX)
mkdir -p "$top$dst"
( cd "$src" && tar cf - bin lib engines LICENSES ) | tar xf - -C "$top$dst"
install -m 755 "$here/nbime-start.sh" "$top$dst/bin/"
# anthy's configuration names its dictionary's place.
conf=$top$dst/engines/anthy/anthy-unicode.conf
sed "s|^prefix .*|prefix $dst/engines/anthy|" "$conf" > "$conf.new" && mv "$conf.new" "$conf"
for f in bin/nbime-anthy bin/nbime-azookey engines/anthy/anthy-unicode.conf LICENSES/README; do
	[ -s "$top$dst/$f" ] || { echo "missing: $f" >&2; exit 1; }
done
( cd "$top" && find . ! -type d | sed 's|^\.||' ) > "$top.plist"
cat > "$top.manifest" <<EOM
name: "$name"
version: "$ver"
origin: "japanese/nbime-engines"
comment: "Conversion engines for Japanese input: azooKey with Zenzai, and anthy"
desc: "The engine servers, dictionaries and models for the NextBSD desktop's Japanese input. Log out and in again after installing. Licenses are in $dst/LICENSES."
maintainer: "wainohito"
www: "https://github.com/wainohito/nextbsd-japanese-input"
prefix: "/usr/local"
categories: [ "japanese" ]
EOM
mkdir -p "$out"
pkg create -M "$top.manifest" -p "$top.plist" -r "$top" -o "$out"
ls -la "$out/$name-$ver.pkg"
