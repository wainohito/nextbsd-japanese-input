#!/bin/sh
# Starts the conversion engine this user chose, under daemon(8), which
# starts it again if it dies.
#   nbime-start.sh               start the chosen one, stop the others
#   nbime-start.sh start ENGINE  start that one too
#   nbime-start.sh ready ENGINE  the same, and wait until it answers; exit
#                                status 1 when it doesn't
#   nbime-start.sh only          stop all but the chosen one
#   nbime-start.sh restart
#   nbime-start.sh stop [ENGINE]
# A server that runs (or is starting) stays.
#
# An engine is a folder engines/NAME, here or in the user's own
# ~/Library/NBIME (which comes first), with engine.plist, which tells the
# settings and the Dock about it, and start, which becomes the server
# (exec). start gets NBIME_ENGINE (its own folder) and NBIME_SOCKET (where
# to listen, also the servers' default). See ENGINES.md.
#
# Who runs this: the Dock's Japanese Input extra when the Dock starts (so
# at login), the settings, and the IME when it can't reach its server. (A
# per-user LaunchAgent would do it, but launchd gives graphical logins no
# user session yet: nextbsd/nextbsd-userland#372.)
N=$(cd "$(dirname "$0")/.." && pwd)
SOCK=/tmp/nbime-$(id -u)
LOGS=$HOME/Library/Logs
mkdir -p "$SOCK" "$LOGS" && chmod 700 "$SOCK"

# The engine's folder.
folder() {
	case $1 in ''|*[!a-z0-9-]*) return 1 ;; esac
	for d in "$HOME/Library/NBIME/engines/$1" "$N/engines/$1"; do
		[ -x "$d/start" ] && [ -r "$d/engine.plist" ] && echo "$d" && return
	done
	return 1
}
installed() { folder "$1" > /dev/null; }
engines() {
	ls "$HOME/Library/NBIME/engines" "$N/engines" 2>/dev/null | sort -u |
	    while read -r e; do installed "$e" && echo "$e"; done
}

# The setting, or what there is: Mozc, else the first by name (the same as
# NBIMESettings).
chosen() {
	e=$(defaults read org.nextbsd.NBInputMethod Engine 2>/dev/null | sed 's/.* //')
	installed "$e" || e=mozc
	installed "$e" || e=$(engines | head -1)
	echo "$e"
}

supervised() { [ -r "$SOCK/$1.pid" ] && kill -0 "$(cat "$SOCK/$1.pid")" 2>/dev/null; }
alive() { [ -S "$SOCK/$1.sock" ] && printf 'PING\n' | nc -U -w 2 "$SOCK/$1.sock" 2>/dev/null | grep -q '^OK'; }

stop_one() {
	supervised "$1" && kill "$(cat "$SOCK/$1.pid")"
	rm -f "${SOCK:?}/${1:?}.pid"
	# One started some other way (by hand, older versions).
	pkill -U "$(id -u)" -f "nbime-$1( |\$)"
}

# Those running, installed or not (one from before, anthy, may be).
stop_but() {
	for e in $( (cd "$SOCK" && ls | sed -n 's/\.pid$//p; s/\.sock$//p'; engines) | sort -u); do
		[ "$e" = "$1" ] || stop_one "$e"
	done
}

start() {
	installed "$1" || { echo "$1: not installed" >&2; return 1; }
	if supervised "$1" || alive "$1"; then
		echo "$1: running"
		return
	fi
	F=$(folder "$1")
	NBIME_ENGINE=$F NBIME_SOCKET=$SOCK/$1.sock \
	    /usr/sbin/daemon -f -r -R 2 -P "$SOCK/$1.pid" -t "nbime-$1" \
	    -o "$LOGS/NBIME-$1.log" "$F/start"
	echo "$1: started"
}

case $1 in
'')	E=$(chosen); start "$E"; stop_but "$E" ;;
start)	start "$2" ;;
ready)	start "$2" || exit 1
	n=0
	until alive "$2"; do
		n=$((n + 1))
		[ $n -lt 75 ] || { stop_one "$2"; echo "$2: no answer" >&2; exit 1; }
		sleep 0.2
	done ;;
only)	sleep 1			# the apps are changing over
	stop_but "$(chosen)" ;;
restart) stop_but ''; sleep 1; start "$(chosen)" ;;
stop)	if [ -n "$2" ]; then stop_one "$2"; else stop_but ''; fi ;;
*)	sed -n 's/^#   //p' "$0" >&2; exit 2 ;;
esac
