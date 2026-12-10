#!/bin/bash
# Runs on a Mac (node/speedr-mac-node): build GNU R from a CRAN tarball into
# PREFIX/R.framework the way CRAN builds its macOS installer, the configure call
# R 4.6.2's arm64 installer records in its etc/Makeconf (the cluster's
# prlprg-bench-build-r-cran, prlprg-bench-infra MAC.md): Apple clang, CRAN's
# gfortran in /opt/gfortran and libraries in /opt/R/arm64, an R framework,
# -falign-functions=64 -g -O2; no X11 and no Tcl/Tk. What varies by version
# comes in the environment (speedr build-env --os macos: the deployment
# target, configure answers), and the code layouts in SPEEDR_LAYOUTS.
#   build-r-macos.sh TARBALL PREFIX PACKAGE    build, install, add PACKAGE (a tarball)
#
# Code layouts: R's code is in libR.dylib (the framework's R is a small
# program). For each PAD in SPEEDR_LAYOUTS other than 0, R is built again into
# PREFIX/layout/PAD with libR.dylib linked behind PAD bytes of filler, its
# first object. A framework names its own path in every library it holds, so a
# layout is a build of its own, not a relinked copy as on Linux.
set -euo pipefail
tarball=$1 prefix=$2 package=$3
export PATH=/opt/R/arm64/bin:/opt/gfortran/bin:/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=en_US.UTF-8
opt='-falign-functions=64 -Wall -g -O2'

build() {  # DEST PAD
    local dest=$1 pad=$2 b
    b=$(mktemp -d /tmp/speedr-build.XXXXXX)
    tar -C "$b" -xzf "$tarball"
    cd "$b"/R-*
    mkdir -p "$dest"
    ./configure "CC=clang -arch arm64" "CXX=clang++ -arch arm64" "OBJC=clang -arch arm64" \
        "FC=/opt/gfortran/bin/gfortran -arch arm64" \
        "CFLAGS=$opt" "CXXFLAGS=$opt" "OBJCFLAGS=$opt" "FCFLAGS=-Wall -g -O2" "F77FLAGS=-Wall -g -O2" \
        "LDFLAGS=-L/opt/R/arm64/lib" "CPPFLAGS=-I/opt/R/arm64/include" \
        --enable-memory-profiling --enable-R-framework="$dest" \
        --with-2025blas --without-C23 --with-x=no --with-tcltk=no \
        --build=aarch64-apple-darwin23 \
        "PKG_CONFIG_PATH=/opt/R/arm64/lib/pkgconfig:/opt/R/arm64/share/pkgconfig:/usr/lib/pkgconfig" \
        > configure.log 2>&1 || { cat configure.log; exit 1; }
    tail -25 configure.log
    make -j8 > make.log 2>&1 || { grep -nE 'error|Error' make.log | head -30; tail -30 make.log; exit 1; }
    if [ "$pad" != 0 ]; then
        printf '\t.text\n\t.globl _speedr_layout_pad\n_speedr_layout_pad:\n\t.space %d, 0\n' "$pad" > pad.s
        clang -arch arm64 -c -o "$PWD/pad.o" pad.s
        # libR's own flags for that link, as make reads them (macOS' make 3.81 has no --eval)
        flags=$(echo 'speedr-ldflags: ; @echo $(LIBR_LDFLAGS)' |
            make -s -C src/main --no-print-directory -f Makefile -f - speedr-ldflags)
        rm src/main/libR.dylib
        make -C src/main libR.dylib LIBR_LDFLAGS="$flags $PWD/pad.o" > relink.log 2>&1 || { cat relink.log; exit 1; }
    fi
    make install > install.log 2>&1 || { tail -30 install.log; exit 1; }
    cd / && rm -rf "$b"
    local R=$dest/R.framework/Resources/bin/R
    [ -z "$package" ] || "$R" CMD INSTALL "$package" ||
        echo "speedr: ${package##*/} does not install on this R; its benchmarks are unsupported here"
    "$R" --slave --vanilla -e 'x <- sum(sapply(1:1e5, function(i) i %% 7)); stopifnot(x == 300000); cat("R runs\n")'
    "$R" --slave --vanilla -e 'for (p in c("MASS", "Matrix")) { library(p, character.only = TRUE); cat(p, format(packageVersion(p)), "loads\n") }'
    echo "speedr: layout $pad: $(nm "$dest"/R.framework/Resources/lib/libR.dylib | awk '$3 == "_Rf_eval" { print "Rf_eval at " $1 }')"
}

clang --version | head -1
build "$prefix" 0
for pad in ${SPEEDR_LAYOUTS:-}; do
    [ "$pad" = 0 ] || build "$prefix/layout/$pad" "$pad"
done
