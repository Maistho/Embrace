#!/bin/bash
# Builds and runs the standalone tests in this directory.
#
# Each Tests/Test*.m file becomes its own executable. A file lists the
# project sources it needs on a line of the form:
#     // SOURCES: Source/Foo.m Source/Bar.m
# and any extra frameworks on a line of the form:
#     // FRAMEWORKS: AudioToolbox CoreAudio
#
# Usage: Tests/run-tests.sh [TestName ...]

set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
build="${TMPDIR:-/tmp}/EmbraceTests"
mkdir -p "$build"

sdk="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)"
target="$(sed -n 's/^MACOSX_DEPLOYMENT_TARGET = //p' "$root/Config/Base.xcconfig")"

if [ $# -gt 0 ]; then
    tests=()
    for name in "$@"; do tests+=("$root/Tests/$name.m"); done
else
    tests=("$root"/Tests/Test*.m)
fi

failed=0

for test in "${tests[@]}"; do
    name="$(basename "$test" .m)"
    sources="$(sed -n 's|^// SOURCES:||p' "$test")"
    frameworks=""
    for fw in $(sed -n 's|^// FRAMEWORKS:||p' "$test"); do
        frameworks="$frameworks -framework $fw"
    done

    echo "== $name"

    # shellcheck disable=SC2086
    if ! xcrun clang -fobjc-arc -g -O0 \
        -isysroot "$sdk" -mmacosx-version-min="$target" \
        -fmodules -fmodules-cache-path="$build/ModuleCache" \
        -I"$root/Source" -I"$root/Tests" -include Foundation/Foundation.h \
        -framework Foundation $frameworks \
        "$test" $(for s in $sources; do echo "$root/$s"; done) \
        -o "$build/$name"
    then
        echo "  build failed"
        failed=1
        continue
    fi

    "$build/$name" || failed=1
done

exit $failed
