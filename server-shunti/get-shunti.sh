#!/bin/sh
# get-shunti.sh [DIR]: shuntelligence Open v2 (shunti IME's conversion
# engine, its clean dictionary and the model S9) for nbime-shunti: the
# engine's source in server-shunti/engine, the rest in server-shunti/shunti
# with the licenses. The files are downloaded, or taken from DIR; either way
# they must be the ones named here. Nothing in them is changed.
#
# The dictionary is the "clean" one: MIT and Mozc's licenses. shunti IME's
# usual one is CC BY-SA 4.0 as a whole.
set -e
cd "$(dirname "$0")"
URL=https://github.com/shuntilettuce/Japanese-IME-for-HarmonyOS-next/releases/download/shuntelligence-open-v2
from=$1
mkdir -p dist
get() {
	[ -f "dist/$1" ] || {
		if [ -n "$from" ]; then cp "$from/$1" "dist/$1.part"; else fetch -o "dist/$1.part" "$URL/$1"; fi
		mv "dist/$1.part" "dist/$1"
	}
	[ "$(sha256 -q "dist/$1")" = "$2" ] || { echo "dist/$1 is not the one from shuntelligence-open-v2" >&2; exit 1; }
}
get shuntelligence-open-engine-v2.zip 2370d2ff77539eb2bebd0bff25ffad4549e4924b69ae37ac47f18d9ddcf272de
get kkc_lex_clean.bin 79664e6f29cc5d2059650e957fc0856e716ede383095c48ccc2ecc88b709f094
get kkc_variants_clean.tsv ea3d41dc049f7b84a93e6d2a843db5655bc336650f61ef5f2b33d317f2749fb4
get shuntelligence-open-S9.bin 38bb28a57010e73b3f45db02c40fe0527c091139f89f083d01c78f19d5999dca
get LICENSE.txt cf3038aa495ce310cf1023da61b6b50d186efadec54bee765b122bcd60f1b8d1
rm -rf engine shunti
mkdir -p engine shunti/LICENSES
# The names in the zip have backslashes in them.
t=$(mktemp -d ./unpack.XXXXXX)
trap 'rm -rf "$t"' EXIT
tar -xf dist/shuntelligence-open-engine-v2.zip -C "$t"
find "$t" -type f | while IFS= read -r f; do
	n=$(printf '%s' "$f" | tr '\\' '/')
	case $n in
	*/expected/*) mkdir -p engine/expected; cp "$f" "engine/expected/${n##*/}" ;;
	*) cp "$f" "engine/${n##*/}" ;;
	esac
done
[ -f engine/engine.cpp ]
cp dist/kkc_lex_clean.bin dist/kkc_variants_clean.tsv shunti/
cp dist/shuntelligence-open-S9.bin shunti/S9.bin
cp dist/LICENSE.txt shunti/LICENSES/shuntelligence-open.txt
cp engine/LICENSE shunti/LICENSES/engine-MIT.txt
echo "shuntelligence Open v2: server-shunti/engine, server-shunti/shunti"
