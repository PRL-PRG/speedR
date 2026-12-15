#!/bin/bash
# Runs on a Windows node (node/speedr-win-node), in Rtools45's bash: build GNU R
# from a CRAN tarball into PREFIX the way CRAN builds its Windows installer,
# with the cluster's build-r.sh (prlprg-bench-infra WINDOWS.md: Rtools45's GCC
# 14, `make all recommended` in src/gnuwin32, -O3; R's own programs and DLLs,
# and packages installed later, without ASLR). R runs where it is built:
# PREFIX is the source tree, built.
#   build-r-windows.sh TARBALL PREFIX PACKAGE   build, add PACKAGE (a tarball)
#
# Code layouts: R's code is in R.dll. For each PAD in SPEEDR_LAYOUTS other than
# 0, PREFIX/layout/PAD is a copy of the build (without its sources) whose R.dll
# is linked again behind PAD bytes of filler, its first object.
set -euo pipefail
tarball=$1 prefix=$2 package=$3
export PATH=/x86_64-w64-mingw32.static.posix/bin:$PATH
noaslr=-Wl,--disable-dynamicbase,--disable-high-entropy-va

smoke() {  # R_HOME: R runs, the packages the suite needs load; where Rf_eval is
    local R=$1/bin/x64/Rterm.exe
    "$R" --slave --vanilla -e 'x <- sum(sapply(1:1e5, function(i) i %% 7)); stopifnot(x == 300000); cat("R runs\n")'
    "$R" --slave --vanilla -e 'for (p in c("MASS", "Matrix")) { library(p, character.only = TRUE); cat(p, format(packageVersion(p)), "loads\n") }'
    # R.dll is stripped: Rf_eval's address from its exports (the name table
    # gives its index into the address table)
    echo "speedr: layout $2: Rf_eval at $(objdump -p "$1/bin/x64/R.dll" | awk '
        /^Export Address Table --/ { e = 1; next }
        /^\[Ordinal\/Name Pointer\] Table/ { e = 0; n = 1; next }
        e && /Export RVA/ { gsub(/[][]/, " "); rva[$1] = $4 }
        n && $NF == "Rf_eval" { print rva[strtonum("0x" $(NF-1))]; exit }')"
}

aslr_free() {  # DLL: its DllCharacteristics have no DYNAMIC_BASE, HIGH_ENTROPY_VA
    local c; c=$(objdump -p "$1" | sed -n 's/^DllCharacteristics[[:space:]]*//p')
    [ $((0x$c & 0x60)) = 0 ] || { echo "$1: ASLR on ($c)" >&2; return 1; }
}

gcc --version | head -1
/c/ProgramData/prlprg-bench/build-r.sh "$tarball" "$prefix" "$(nproc)"
[ -z "$package" ] || "$prefix/bin/x64/Rcmd.exe" INSTALL "$package" ||
    echo "speedr: ${package##*/} does not install on this R; its benchmarks are unsupported here"
smoke "$prefix" 0

for pad in ${SPEEDR_LAYOUTS:-}; do
    [ "$pad" != 0 ] || continue
    dest=$prefix/layout/$pad
    mkdir -p "$dest"
    (cd "$prefix" && tar -cf - --exclude=./src --exclude=./layout .) | tar -xf - -C "$dest"
    cd "$prefix/src/gnuwin32"
    printf '\t.text\n\t.globl speedr_layout_pad\nspeedr_layout_pad:\n\t.space %d, 0\n' "$pad" > pad.s
    gcc -c -o pad.o pad.s
    # R.dll's own flags (Makefile: R-DLLFLAGS), the filler first, and without
    # ASLR, as build-r.sh leaves R's DLLs
    rm -f R.dll
    make R.dll R-DLLFLAGS="-mwindows $noaslr $PWD/pad.o" > "relink-$pad.log" 2>&1 ||
        { cat "relink-$pad.log"; exit 1; }
    aslr_free R.dll
    cp R.dll "$dest/bin/x64/R.dll"
    cd /
    smoke "$dest" "$pad"
done
# src/gnuwin32/R.dll is the last layout's now; the build's own is bin/x64/R.dll
