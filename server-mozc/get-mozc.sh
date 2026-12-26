#!/bin/sh
# get-mozc.sh [amd64|arm64] [PACKAGE]: puts Mozc's server, with its
# licenses, in server-mozc/mozc, from FreeBSD's ja-mozc-server package
# (japanese/mozc-server). It runs on NextBSD as it is.
#
# The package is downloaded, or the file PACKAGE is taken; either way it
# must be the one named here. FreeBSD keeps only its newest build, so when
# the download is gone: update VER and the sums (check the new package
# with pkg and FreeBSD's fingerprints first), or give a saved PACKAGE.
set -e
cd "$(dirname "$0")"
arch=${1:-$(uname -m)}
VER=3.35.6354.101_1
case $arch in
amd64|x86_64)
	arch=amd64 SUM=d0485c39ef9568b399fc9bafd759b571a1f9805507211becc07577bc11ee376e ;;
arm64|aarch64)
	arch=aarch64 SUM=b712c1c5b070ab88b84f1b77fd0679c06f02c07bedc5469d0eba012b420912c0 ;;
*)	echo "no Mozc for $arch" >&2; exit 1 ;;
esac
file=$2
if [ -z "$file" ]; then
	file=ja-mozc-server-$VER-$arch.pkg
	[ -f "$file" ] || {
		fetch -o "$file.part" "https://pkg.freebsd.org/FreeBSD:15:$arch/latest/All/ja-mozc-server-$VER.pkg"
		mv "$file.part" "$file"
	}
fi
[ "$(sha256 -q "$file")" = "$SUM" ] || { echo "$file is not ja-mozc-server $VER for $arch" >&2; exit 1; }
t=$(mktemp -d ./unpack.XXXXXX)
trap 'rm -rf "$t"' EXIT
tar -xf "$file" -C "$t" 2>/dev/null
rm -rf mozc
mkdir -p mozc/LICENSES
install -m 755 "$t/usr/local/libexec/mozc_server" mozc/
cp "$t/usr/local/share/licenses/ja-mozc-server-$VER"/* mozc/LICENSES/
rm -f mozc/LICENSES/catalog.mk
echo "Mozc $VER ($arch): server-mozc/mozc"
