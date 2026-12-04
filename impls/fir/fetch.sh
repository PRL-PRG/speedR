#!/bin/bash
# impls/fir/fetch.sh BASE_TARBALL, in a fresh checkout of r-compile-server
# with its submodules, in the fir image, with network:
# - the repository's benchmarking support, commit 4ed03bb of its branch
#   r-benchmarking (benchmarks/fir-profile.R's status counters, the server's
#   port and compile times, rcp's constant pool fix), on top of the commit,
#   unless the commit has it. Where it does not apply, as on main after its
#   merge of 3 Dec 2026, benchmarking-main.patch is the same commit ported;
# - the recommended packages of the GNU R release R/ patches, as for rcp;
# - Maven and everything the compile server's build downloads, so that
#   build.sh builds it offline.
set -euo pipefail
base=$1
here=$(cd "$(dirname "$0")" && pwd)
benchmarking=4ed03bb669edd948a020ba2fb1a669c6f48fc79b

if ! grep -q rsh_fir_status client/rsh/R/rsh.R; then
    git fetch -q origin "$benchmarking"
    if ! git -c user.name=speedr -c user.email=speedr@localhost cherry-pick --no-commit FETCH_HEAD >/dev/null; then
        git cherry-pick --abort 2>/dev/null || true
        git reset -q --hard
        git apply --index "$here/benchmarking-main.patch" ||
            { echo "fir: the benchmarking support applies neither as $benchmarking nor as benchmarking-main.patch" >&2; exit 1; }
        echo "fir: benchmarking support from benchmarking-main.patch"
    else
        echo "fir: benchmarking support from $benchmarking"
    fi
fi

v=$(cut -d' ' -f1 R/VERSION)
b=$(basename "$base" .tar.gz)   # R-4.5.2: the tarball's top directory too
[ "$b" = "R-$v" ] || { echo "FIŘ's R is $v, its base is $b: fix base in impl.toml" >&2; exit 1; }
tar --warning=no-unknown-keyword -xzf "$base" -C R/src/library/Recommended --strip-components=4 \
    --wildcards "$b/src/library/Recommended/*.tar.gz"
R/tools/link-recommended

# the server's Java sources from proto/, then everything its build needs
make -C proto
(
    cd server
    MAVEN_USER_HOME=$PWD/../.mvn-home ./mvnw -B -q -Dmaven.repo.local="$PWD/../.m2" -Dmaven.test.skip=true \
        compile org.apache.maven.plugins:maven-dependency-plugin:3.11.0:copy-dependencies -DincludeScope=runtime
)
rm -rf server/target
