#!/bin/sh
# Fetches the NextBSD sources that terminal/ and webkit-gnustep/ change, at
# the commits their nbime-input-method.patch was made against:
#   <dir>/upstream   as released
#   <dir>/src        with the patch applied (what gmake builds)
# A directory that already has src/ is left alone; remove it to start again.
set -e
cd "$(dirname "$0")"

get() {	# url file
	if command -v fetch >/dev/null 2>&1; then fetch -q -o "$2" "$1"
	else curl -fsSL -o "$2" "$1"; fi
}

# nextbsd/apps-terminal
T=bb8297fbd0de45478e775ed0f795995142375f2c
if [ ! -d terminal/src ]; then
	rm -rf terminal/upstream
	mkdir -p terminal/upstream
	get https://github.com/nextbsd/apps-terminal/archive/$T.tar.gz terminal/upstream.tar.gz
	tar -xzf terminal/upstream.tar.gz -C terminal/upstream --strip-components 1
	rm terminal/upstream.tar.gz
	cp -R terminal/upstream terminal/src
	(cd terminal/src && patch -s -p1 < ../nbime-input-method.patch)
	echo "terminal: apps-terminal ${T%"${T#???????}"} + nbime-input-method.patch"
fi

# nextbsd/WebKit, branch gnustep: only the GNUstep layer
W=327cd8977e598fcf98175e0f8e980e04721d1c19
P=Source/WebKit/UIProcess/API/wpe/gnustep
F="GSWebBackForwardList.h GSWebBackForwardList.m GSWebBackForwardListInternal.h
GSWebDataSource.h GSWebDataSource.m GSWebDataSourceInternal.h
GSWebDownload.h GSWebDownload.m GSWebDownloadInternal.h
GSWebFrame.h GSWebFrame.m GSWebFrameInternal.h
GSWebPreferences.h GSWebPreferences.m GSWebRunLoop.h GSWebRunLoop.m
WebKitGNUstep.h WebView.h WebView.m"
if [ ! -d webkit-gnustep/src ]; then
	rm -rf webkit-gnustep/upstream
	mkdir -p webkit-gnustep/upstream
	for f in $F; do
		get https://raw.githubusercontent.com/nextbsd/WebKit/$W/$P/$f webkit-gnustep/upstream/$f
	done
	cp -R webkit-gnustep/upstream webkit-gnustep/src
	# The patch is relative to WebKit's top directory (git apply there).
	(cd webkit-gnustep/src && patch -s -p7 < ../nbime-input-method.patch)
	echo "webkit-gnustep: WebKit ${W%"${W#????????}"} ($P) + nbime-input-method.patch"
fi
