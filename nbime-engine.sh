#!/bin/sh
# Adds conversion engines for this user, in ~/Library/NBIME/engines, and
# takes them away. Nothing runs as root. The settings app runs it, with
# what it read in the catalog.
#   nbime-engine.sh catalog URL SIGNERS DIR
#	fetches the catalog and its signature (URL.sig) and puts the catalog
#	in DIR/catalog.plist. Exit status 3: not signed by one of SIGNERS;
#	5: older than one this user has had (its Serial, kept in
#	~/Library/NBIME/catalog.serial).
#   nbime-engine.sh add NAME URL SIZE SHA256
#	fetches the engine's archive (as it comes: engines/.NAME.part), checks
#	it, and puts it in place. Exit status 3: not the file the catalog
#	named; 4: not an engine.
#   nbime-engine.sh remove NAME
#	stops its server and takes it away. Its settings stay.
# Exit status 1: the network, or the disk.
umask 022
E=$HOME/Library/NBIME/engines
start=$(dirname "$0")/nbime-start.sh

name_ok() { case $1 in ''|-*|*[!a-z0-9-]*) echo "bad name: $1" >&2; exit 2 ;; esac; }
# Another program's connection must not be used: https, or a local file.
url_ok() { case $1 in https://*|file:///*) ;; *) echo "bad address: $1" >&2; exit 2 ;; esac; }

# In the background, so that stopping this stops the download at once.
get() { fetch -q -T 30 -o "$1" "$2" & pid=$!; wait $pid; }
trap '[ -z "$pid" ] || kill $pid 2>/dev/null; exit 1' INT TERM

case $1 in
catalog)
	url=$2 signers=$3 dir=$4
	url_ok "$url"
	mkdir -p "$dir" || exit 1
	t=$(mktemp -d "$dir/get.XXXXXX") || exit 1
	trap 'rm -rf "${t:?}"' EXIT
	get "$t/catalog" "$url" && get "$t/sig" "$url.sig" || exit 1
	ssh-keygen -Y verify -f "$signers" -I nbime -n nbime-engines -s "$t/sig" \
	    < "$t/catalog" > /dev/null 2>&1 || { echo "the signature is not right" >&2; exit 3; }
	# A right signature stays right: an old list could be sent again, to
	# bring back an engine with a hole in it. make-catalog.sh writes the
	# number on the first line.
	seen=$HOME/Library/NBIME/catalog.serial
	new=$(sed -n '1s/^{ Format = 1; Serial = \([0-9]\{1,15\}\);.*/\1/p' "$t/catalog")
	old=$(head -1 "$seen" 2>/dev/null)
	case $old in ''|*[!0-9]*) old=0 ;; esac
	[ -n "$new" ] && [ "$new" -ge "$old" ] || { echo "an older list" >&2; exit 5; }
	if [ "$new" != "$old" ]; then
		mkdir -p "$HOME/Library/NBIME" && echo "$new" > "$t/serial" &&
		    mv "$t/serial" "$seen" || exit 1
	fi
	mv "$t/catalog" "$dir/catalog.plist" ;;
add)
	name=$2 url=$3 size=$4 sum=$5
	name_ok "$name"; url_ok "$url"
	mkdir -p "$E" || exit 1
	part=$E/.$name.part new=$E/.$name.new old=$E/.$name.old
	clean() { rm -rf "${part:?}" "${new:?}"; }
	clean
	trap clean EXIT
	get "$part" "$url" || exit 1
	[ "$(stat -f %z "$part")" = "$size" ] && [ "$(sha256 -q "$part")" = "$sum" ] ||
	    { echo "not the file in the catalog" >&2; exit 3; }
	mkdir "$new" && tar -xf "$part" -C "$new" --no-same-owner || exit 4
	[ -x "$new/$name/start" ] && [ -r "$new/$name/engine.plist" ] &&
	    [ "$(ls -A "$new")" = "$name" ] || { echo "not an engine" >&2; exit 4; }
	# In place of the one from before, which comes back if that fails.
	rm -rf "${old:?}"
	[ ! -e "$E/$name" ] || mv "$E/$name" "$old" || exit 1
	mv "$new/$name" "$E/$name" || { [ ! -e "$old" ] || mv "$old" "$E/$name"; exit 1; }
	rm -rf "${old:?}" ;;
remove)
	name=$2
	name_ok "$name"
	[ -d "$E/$name" ] || { echo "$name: not here" >&2; exit 2; }
	# Out of sight first: nothing starts it again.
	old=$E/.$name.old
	rm -rf "${old:?}"
	mv "$E/$name" "$old" || exit 1
	sh "$start" stop "$name"
	rm -rf "${old:?}" ;;
*)	sed -n 's/^#   //p' "$0" >&2; exit 2 ;;
esac
