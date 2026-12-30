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
# ARCHIVE=1 makes nbime-ENGINE-VERSION-ARCH.tar.xz instead, with the engine's
# folder alone, for a catalog (make-catalog.sh): a user adds it in the
# settings.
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
	sed "s/^}\$/  Version = \"$ver\"; }/" "$here/server-$1/engine.plist" > "$D/engines/$1/engine.plist"
	install -m 755 "$here/server-$1/start" "$D/engines/$1/"
}
case $engine in
common)
	comment="Starts the conversion engines of Japanese input"
	desc="nbime-start.sh, which runs the conversion engine chosen in Japanese Input, and nbime-engine.sh, which adds engines for a user. The engines are packages of their own: nbime-mozc is the standard one."
	licenses=$dst/LICENSES/nbime-common-MIT.txt deps=
	mkdir -p "$D/LICENSES"
	install -m 755 "$here/nbime-start.sh" "$here/nbime-engine.sh" "$D/bin/"
	install -m 644 "$here/pkg/catalog.conf" "$here/pkg/catalog.signers" "$D/"
	cp "$here/LICENSE" "$D/LICENSES/nbime-common-MIT.txt"
	need="catalog.conf catalog.signers bin/nbime-start.sh bin/nbime-engine.sh LICENSES/nbime-common-MIT.txt" ;;
mozc)
	comment="Mozc for Japanese input, the standard conversion engine"
	desc="Mozc's conversion server (from FreeBSD's ja-mozc-server) and nbime-mozc, which connects it to the NextBSD desktop's Japanese input. Log out and in again after installing."
	licenses=$dst/engines/mozc/LICENSES
	cp -R "$here/server-mozc/mozc" "$D/engines/mozc"
	install -m 755 "$here/server-mozc/nbime-mozc" "$D/engines/mozc/"
	cp "$here/LICENSE" "$D/engines/mozc/LICENSES/nbime-mozc-MIT"
	describe mozc
	need="engines/mozc/nbime-mozc engines/mozc/mozc_server engines/mozc/LICENSES/BSD3CLAUSE" ;;
azookey)
	src=${3:?NBIMEDIR}
	comment="azooKey with Zenzai for Japanese input, a second conversion engine"
	desc="azooKey's conversion server, its dictionary and the Zenzai models for the NextBSD desktop's Japanese input. More accurate than Mozc, with more memory. Choose it in Japanese Input after installing."
	licenses=$dst/engines/azookey/LICENSES
	A=$D/engines/azookey
	mkdir -p "$A"
	# From before an engine was one folder, too: bin, lib, LICENSES beside it.
	for f in "$src"/bin/nbime-azookey "$src"/bin/*.bundle "$src"/lib "$src"/LICENSES \
	    "$src"/engines/azookey/*; do
		case $f in *'*'*) continue ;; esac
		[ ! -e "$f" ] || cp -R "$f" "$A/"
	done
	rm -rf "$A"/lib/libanthy* "$A"/LICENSES/*[Aa]nthy* "$A/LICENSES/README" \
	    "$A"/LICENSES/nbime-*-MIT.txt "$A/llama"
	cp "$here"/server-azookey/LICENSES/* "$A/LICENSES/"
	cp "$here/LICENSE" "$A/LICENSES/nbime-azookey-MIT.txt"
	describe azookey
	need="engines/azookey/nbime-azookey engines/azookey/models/v3.2-small.gguf engines/azookey/lib/libswiftCore.so engines/azookey/LICENSES/azooKey-MIT.txt engines/azookey/LICENSES/NOTICE.txt engines/azookey/LICENSES/CC-BY-SA-4.0.txt" ;;
shunti)
	comment="shuntelligence for Japanese input, an accurate conversion engine"
	desc="shunti IME's conversion engine with its clean dictionary and the model S9, for the NextBSD desktop's Japanese input. More accurate than Mozc, with more memory. Choose it in Japanese Input after installing."
	licenses=$dst/engines/shunti/LICENSES
	cp -R "$here/server-shunti/shunti" "$D/engines/shunti"
	install -m 755 "$here/server-shunti/nbime-shunti" "$D/engines/shunti/"
	cp "$here/LICENSE" "$D/engines/shunti/LICENSES/nbime-shunti-MIT.txt"
	describe shunti
	need="engines/shunti/nbime-shunti engines/shunti/kkc_lex_clean.bin engines/shunti/kkc_variants_clean.tsv engines/shunti/S9.bin engines/shunti/LICENSES/shuntelligence-open.txt" ;;
*)	echo "usage: make-engines-pkg.sh common|mozc|shunti OUTDIR | azookey OUTDIR NBIMEDIR" >&2; exit 2 ;;
esac
for f in $need; do
	[ -s "$D/$f" ] || { echo "missing: $f" >&2; exit 1; }
done
find "$top" -name '._*' -delete
mkdir -p "$out"
case ${ARCH:-$(uname -m)} in
amd64|x86_64)	cpu=x86-64 abi=amd64 ;;
arm64|aarch64)	cpu=aarch64 abi=aarch64 ;;
*)	echo "unknown ARCH" >&2; exit 1 ;;
esac
for f in "$D"/engines/*/nbime-* "$D"/engines/mozc/mozc_server; do
	[ ! -e "$f" ] || file -b "$f" | grep -q "$cpu" || { echo "$(basename "$f") is not for $cpu" >&2; exit 1; }
done
if [ -n "$ARCHIVE" ]; then
	a=$out/nbime-$engine-$ver-$abi
	tar -cJf "$a.tar.xz" --options xz:threads=0 --uid 0 --gid 0 -C "$D/engines" "$engine"
	ls -la "$a.tar.xz"
	exit
fi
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
# This system's ABI (NextBSD:27:amd64), with the package's processor.
ABI=$(pkg config ABI | sed "s/[^:]*$/$abi/") pkg create -M "$top.manifest" -p "$top.plist" -r "$top" -o "$out"
ls -la "$out/nbime-$engine-$ver.pkg"
