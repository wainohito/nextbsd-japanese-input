#!/bin/sh
# Starts the NBInputMethod engine servers for the current user, each under
# daemon(8), which starts it again if it dies. Idempotent: servers that
# run (or are starting) stay.
#   nbime-start.sh [restart|stop]
#   NBIME_ZENZ=small|xsmall|off   which Zenzai model to load (default: the
#                                 ZenzaiModel setting, else small)
# Zenzai starts on or off as the shared setting says (the settings app and
# the Dock's Japanese Input panel: defaults domain org.nextbsd.NBInputMethod,
# keys Zenzai and ZenzaiModel).
#
# Who runs this: the Dock's Japanese Input extra when the Dock starts (so
# at login), the IME when it can't reach a server, and the extra's
# "restart" item. (A per-user LaunchAgent would do it, but launchd gives
# graphical logins no user session yet: nextbsd/nextbsd-userland#372.)
# The programs: where this script is (~/Library/NBIME from install.sh, or
# /Local/Library/NBIME from the NextBSD-ja-input package). Its lib holds
# the libraries they need (Swift's runtime, anthy) when it's a package.
N=$(cd "$(dirname "$0")/.." && pwd)
[ -d "$N/lib" ] && export LD_LIBRARY_PATH="$N/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
SRC=$HOME/src/nbime
SOCK=/tmp/nbime-$(id -u)
LOGS=$HOME/Library/Logs
mkdir -p "$SOCK" "$LOGS" && chmod 700 "$SOCK"

# Installed servers first (install.sh), else the build trees.
bin() {
	if [ -x "$N/bin/$1" ]; then echo "$N/bin/$1"; else echo "$2"; fi
}
supervised() { [ -r "$SOCK/$1.pid" ] && kill -0 "$(cat "$SOCK/$1.pid")" 2>/dev/null; }
alive() { [ -S "$SOCK/$1.sock" ] && printf 'PING\n' | nc -U -w 2 "$SOCK/$1.sock" 2>/dev/null | grep -q '^OK'; }

stop() {
	for e in anthy azookey; do
		supervised $e && kill "$(cat "$SOCK/$e.pid")"
		rm -f "$SOCK/$e.pid"
	done
	# Servers started some other way (by hand, older versions).
	pkill -U "$(id -u)" -f 'nbime-(anthy|azookey)( |$)'
	sleep 1
}

# start NAME COMMAND...: under daemon(8), restarted 2 s after it exits.
start() {
	name=$1; shift
	if supervised $name || alive $name; then
		echo "$name: running"
		return
	fi
	/usr/sbin/daemon -f -r -R 2 -P "$SOCK/$name.pid" -t "nbime-$name" \
	    -o "$LOGS/NBIME-$name.log" "$@"
	echo "$name: started"
}

case $1 in
stop)	stop; exit 0 ;;
restart) stop ;;
esac

A=$N/engines/anthy
start anthy "$(bin nbime-anthy "$SRC/server-anthy/nbime-anthy")" \
    -c "$A/anthy-unicode.conf" -d "$A/share/anthy-unicode/"

setting() { defaults read org.nextbsd.NBInputMethod "$1" 2>/dev/null | sed 's/.* //'; }
MODEL=${NBIME_ZENZ:-$(setting ZenzaiModel)}
case $MODEL in small|xsmall|off) ;; *) MODEL=small ;; esac
[ "$MODEL" = off ] || [ -r "$N/engines/azookey/models/v3.2-$MODEL.gguf" ] || MODEL=small
Z=
case $MODEL in
off)	;;
*)	Z="--zenz $N/engines/azookey/models/v3.2-$MODEL.gguf"
	case $(setting Zenzai) in
	NO|0) Z="$Z --zenzai-off" ;;
	esac ;;
esac
start azookey "$(bin nbime-azookey "$SRC/server-azookey/.build/out/Products/Release-freebsd-x86_64/nbime-azookey")" $Z
