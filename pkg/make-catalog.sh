#!/bin/sh
# make-catalog.sh DIR KEY
# Makes DIR/catalog.plist, the list of the engines in DIR
# (nbime-*.tar.xz, from ARCHIVE=1 make-engines-pkg.sh), and signs it with
# KEY, an ssh key: DIR/catalog.plist.sig. Publish the folder as it is: the
# archives are looked for beside the catalog. One archive for each engine
# and processor.
#
# The list's Serial is the time it was made: computers refuse one older than
# they have had. So make a new list to go back to older engines, too, and
# keep this computer's clock right.
#
# The settings app offers the engines when the folder of nbime-start.sh's
# bin has catalog.conf, `{ URL = "https://.../catalog.plist"; }`, and
# catalog.signers, the public key: `nbime namespaces="nbime-engines"
# ssh-ed25519 AAAA...`.
set -e
dir=${1:?DIR} key=${2:?KEY}
cd "$dir"
t=$(mktemp -d ./catalog.XXXXXX)
trap 'rm -rf "${t:?}"' EXIT
for a in nbime-*.tar.xz; do
	name=$(tar -tf "$a" | sed -n 's|^\([a-z0-9-]*\)/engine\.plist$|\1|p')
	[ -n "$name" ] || { echo "$a: no engine in it" >&2; exit 1; }
	arch=${a##*-}; arch=${arch%.tar.xz}
	mkdir -p "$t/$name"
	[ ! -e "$t/$name/$arch" ] || { echo "$name: two for $arch" >&2; exit 1; }
	tar -xOf "$a" "$name/engine.plist" > "$t/$name/info"
	echo "{ Arch = $arch; File = \"$a\"; Size = $(stat -f %z "$a"); SHA256 = \"$(sha256 -q "$a")\"; }" > "$t/$name/$arch"
done
{
	echo "{ Format = 1; Serial = $(date +%s); Made = \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"; Engines = ("
	first=1
	for e in "$t"/*/; do
		[ -n "$first" ] || echo ","
		first=
		echo "{ Name = \"$(basename "$e")\"; Info ="
		cat "$e/info"
		echo "; Files = ("
		n=
		for f in "$e"/*; do
			[ "$(basename "$f")" != info ] || continue
			[ -z "$n" ] || echo ","
			n=1
			cat "$f"
		done
		echo "); }"
	done
	echo "); }"
} > "$t/catalog.plist"
ssh-keygen -q -Y sign -f "$key" -n nbime-engines "$t/catalog.plist"
mv "$t/catalog.plist" "$t/catalog.plist.sig" .
ls -l catalog.plist catalog.plist.sig
