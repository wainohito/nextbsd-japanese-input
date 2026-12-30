#!/bin/sh
# make-engines-pkg.sh common OUTDIR
# make-engines-pkg.sh mozc OUTDIR
# make-engines-pkg.sh azookey OUTDIR NBIMEDIR
# make-engines-pkg.sh shunti OUTDIR
#
# Packages a conversion engine alone, for a NextBSD desktop that has the
# GNUstep parts (nextbsd-desktop builds them from this repository):
#   nbime-common    nbime-start.sh, which starts any engine; the others
#                   need it, and none needs another engine.
#   nbime-mozc      Mozc, the standard engine. Build server-mozc and run
#                   server-mozc/get-mozc.sh first.
#   nbime-azookey   azooKey with Zenzai, beside it. NBIMEDIR is an NBIME
#                   folder with azooKey in it (~/Library/NBIME after
#                   install.sh, or NextBSD-ja-input's).
#   nbime-shunti    shuntelligence, beside it. Run server-shunti/get-shunti.sh
#                   and build server-shunti first.
#
# ARCH=arm64 marks the package for arm64, when its programs were built for
# it on another machine (get-mozc.sh arm64).
#
# Everything goes to /usr/local/lib/nbime, where NextBSD's pkg lets other
# packages install, so there are no scripts to put files in place. Nothing
# here depends on the desktop's build. The IME, its Dock extra and its
# settings find the engines by themselves (NBIMEProgramDir).
set -e
engine=$1 out=${2:?OUTDIR}
here=$(cd "$(dirname "$0")/.." && pwd)
ver=${VERSION:-0.2.$(date +%Y%m%d)}
dst=/usr/local/lib/nbime
top=$(mktemp -d /tmp/nbime-engines.XXXXXX)
trap 'rm -rf "$top" "$top.plist" "$top.manifest"' EXIT
D=$top$dst
mkdir -p "$D/bin" "$D/engines"
deps="deps: { nbime-common: { origin: \"japanese/nbime-common\", version: \"$ver\" } }"
# What tells the settings and the Dock about the engine, and starts it.
describe() {
	install -m 644 "$here/server-$1/engine.plist" "$D/engines/$1/"
	install -m 755 "$here/server-$1/start" "$D/engines/$1/"
}
case $engine in
common)
	comment="Starts the conversion engines of Japanese input"
	desc="nbime-start.sh, which runs the conversion engine chosen in Japanese Input. The engines are packages of their own: nbime-mozc is the standard one."
	licenses=$dst/LICENSES/nbime-common-MIT.txt deps=
	mkdir -p "$D/LICENSES"
	install -m 755 "$here/nbime-start.sh" "$D/bin/"
	cp "$here/LICENSE" "$D/LICENSES/nbime-common-MIT.txt"
	need="bin/nbime-start.sh LICENSES/nbime-common-MIT.txt" ;;
mozc)
	comment="Mozc for Japanese input, the standard conversion engine"
	desc="Mozc's conversion server (from FreeBSD's ja-mozc-server) and nbime-mozc, which connects it to the NextBSD desktop's Japanese input. Log out and in again after installing."
	licenses=$dst/engines/mozc/LICENSES
	install -m 755 "$here/server-mozc/nbime-mozc" "$D/bin/"
	cp -R "$here/server-mozc/mozc" "$D/engines/mozc"
	cp "$here/LICENSE" "$D/engines/mozc/LICENSES/nbime-mozc-MIT"
	describe mozc
	need="bin/nbime-mozc engines/mozc/mozc_server engines/mozc/LICENSES/BSD3CLAUSE" ;;
azookey)
	src=${3:?NBIMEDIR}
	comment="azooKey with Zenzai for Japanese input, a second conversion engine"
	desc="azooKey's conversion server, its dictionary and the Zenzai models for the NextBSD desktop's Japanese input. More accurate than Mozc, with more memory. Choose it in Japanese Input after installing."
	licenses=$dst/LICENSES
	( cd "$src" && tar cf - --exclude 'libanthy*' --exclude 'anthy*' --exclude README \
	    bin/nbime-azookey bin/*.bundle lib engines/azookey/models LICENSES ) | tar xf - -C "$D"
	describe azookey
	need="bin/nbime-azookey engines/azookey/models/v3.2-small.gguf lib/libswiftCore.so LICENSES/azooKey-MIT.txt" ;;
shunti)
	comment="shuntelligence for Japanese input, an accurate conversion engine"
	desc="shunti IME's conversion engine with its clean dictionary and the model S9, for the NextBSD desktop's Japanese input. More accurate than Mozc, with more memory. Choose it in Japanese Input after installing."
	licenses=$dst/engines/shunti/LICENSES
	install -m 755 "$here/server-shunti/nbime-shunti" "$D/bin/"
	cp -R "$here/server-shunti/shunti" "$D/engines/shunti"
	cp "$here/LICENSE" "$D/engines/shunti/LICENSES/nbime-shunti-MIT.txt"
	describe shunti
	need="bin/nbime-shunti engines/shunti/kkc_lex_clean.bin engines/shunti/kkc_variants_clean.tsv engines/shunti/S9.bin engines/shunti/LICENSES/shuntelligence-open.txt" ;;
*)	echo "usage: make-engines-pkg.sh common|mozc|shunti OUTDIR | azookey OUTDIR NBIMEDIR" >&2; exit 2 ;;
esac
for f in $need; do
	[ -s "$D/$f" ] || { echo "missing: $f" >&2; exit 1; }
done
find "$top" -name '._*' -delete
( cd "$top" && find . ! -type d | sed 's|^\.||' ) > "$top.plist"
cat > "$top.manifest" <<EOM
name: "nbime-$engine"
version: "$ver"
origin: "japanese/nbime-$engine"
comment: "$comment"
desc: "$desc Licenses are in $licenses."
maintainer: "wainohito"
www: "https://github.com/wainohito/nextbsd-japanese-input"
prefix: "/usr/local"
categories: [ "japanese" ]
$deps
EOM
mkdir -p "$out"
case ${ARCH:-$(uname -m)} in
amd64|x86_64)	cpu=x86-64 abi=amd64 ;;
arm64|aarch64)	cpu=aarch64 abi=aarch64 ;;
*)	echo "unknown ARCH" >&2; exit 1 ;;
esac
for f in "$D"/bin/nbime-mozc "$D"/bin/nbime-azookey "$D"/engines/mozc/mozc_server; do
	[ ! -e "$f" ] || file -b "$f" | grep -q "$cpu" || { echo "$(basename "$f") is not for $cpu" >&2; exit 1; }
done
# This system's ABI (NextBSD:27:amd64), with the package's processor.
ABI=$(pkg config ABI | sed "s/[^:]*$/$abi/") pkg create -M "$top.manifest" -p "$top.plist" -r "$top" -o "$out"
ls -la "$out/nbime-$engine-$ver.pkg"
