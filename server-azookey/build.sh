#!/bin/sh
# Builds nbime-azookey on NextBSD with FreeBSD's swift6 (unpacked into
# ~/opt/swift-root, see ~/opt/swenv.sh) and azooKey's llama.cpp fork built
# as static CPU libraries in ~/Library/NBIME/engines/azookey/llama.
#
# Workarounds:
#  - NextBSD's /usr/include/_foundation_unicode/module.modulemap redefines
#    the toolchain's _FoundationICU module: a clang VFS overlay hides it.
#  - AzooKeyKanaKanjiConverter's Package.swift enables the linked llama
#    backend for Linux/Windows only: ../../AzooKeyKanaKanjiConverter has
#    the os(FreeBSD) patch (Package.swift.orig is upstream).
set -e
. "$HOME/opt/swenv.sh"
cd "$(dirname "$0")"
L=$HOME/Library/NBIME/engines/azookey/llama/lib
O=$HOME/opt/icu-overlay.yaml
swift build -c release -j 4 \
    -Xswiftc -Xcc -Xswiftc -ivfsoverlay -Xswiftc -Xcc -Xswiftc "$O" \
    -Xcc -ivfsoverlay -Xcc "$O" \
    -Xlinker -L"$L" -Xlinker -lggml -Xlinker -lggml-cpu -Xlinker -lggml-base -Xlinker -lc++ \
    -Xlinker -rpath -Xlinker "$SW/lib/swift/freebsd" "$@"
