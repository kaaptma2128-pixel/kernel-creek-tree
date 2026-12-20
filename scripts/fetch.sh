#!/bin/bash
# fetch.sh -- materialise every component at its pinned SHA, with upstream fallback.
#
# Two sources per component: the fork (which carries our commits) and the original upstream
# (which does not). The manifest records both, so this works even if the fork is deleted:
# in that case the components land at the upstream SHAs and patch.sh re-applies our delta.
#
# usage: ./fetch.sh [workdir]     (default: ./src)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)

ROOT=${1:-$REPO/rebuild}
MANIFEST=$REPO/manifest/components.tsv

mkdir -p "$ROOT"
cd "$ROOT"

say() { printf '\033[1m%s\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------------------
say "1. reading the manifest"
CLONE=""
while IFS=$'\t' read -r comp dir fork branch sha upstream up_branch; do
    case "$comp" in \#*|"") continue ;; esac
    if [ -d "$dir/.git" ]; then
        echo "  $comp: present, checking sha"
        have=$(git -C "$dir" rev-parse HEAD)
        [ "$have" = "$sha" ] && echo "    ok $sha" || echo "    AT $have (want $sha)"
        continue
    fi

    # Try the fork at the pinned SHA. A shallow fetch of one SHA is far cheaper than a clone.
    if git init -q "$dir" 2>/dev/null &&
       git -C "$dir" remote add origin "$fork" 2>/dev/null; then
        if git -C "$dir" fetch -q --depth 1 origin "$sha" 2>/dev/null; then
            git -C "$dir" checkout -q FETCH_HEAD
            echo "  $comp: fork@$sha"
            continue
        fi
        if git -C "$dir" fetch -q --depth 50 origin "$branch" 2>/dev/null; then
            git -C "$dir" checkout -q FETCH_HEAD 2>/dev/null || true
            got=$(git -C "$dir" rev-parse HEAD 2>/dev/null || echo "")
            if [ "$got" = "$sha" ] || git -C "$dir" cat-file -e "$sha" 2>/dev/null; then
                git -C "$dir" checkout -q "$sha" 2>/dev/null || true
                echo "  $comp: fork@$branch -> $sha"
                continue
            fi
        fi
    fi

    # Fall back to upstream (our commits are then applied by patch.sh)
    rm -rf "$dir"; git init -q "$dir"; git -C "$dir" remote add origin "$upstream"
    if git -C "$dir" fetch -q --depth 1 origin "$up_branch" 2>/dev/null; then
        git -C "$dir" checkout -q FETCH_HEAD
        echo "  $comp: UPSTREAM FALLBACK ($upstream $up_branch) -- fork unavailable"
        CLONE="$CLONE $comp"
    else
        echo "  $comp: FAILED both fork and upstream" >&2
    fi
done < "$MANIFEST"

# ---------------------------------------------------------------------------------------
say "2. toolchain (the drop's own compiler: clang 14.0.7, build 8508608)"
TC=$REPO/toolchains
mkdir -p "$TC"
if [ ! -x "$TC/clang-r450784e/bin/clang" ]; then
    curl -sSfL -o "$TC/clang.tar.gz" \
      'https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android-gs-bluejay-5.10-android13-qpr3/clang-r450784e.tar.gz'
    mkdir -p "$TC/clang-r450784e"
    tar -xzf "$TC/clang.tar.gz" -C "$TC/clang-r450784e"
fi
"$TC/clang-r450784e/bin/clang" --version | head -1 | sed 's/^/  /'

[ -n "$CLONE" ] && { echo; echo "NOTE: applied upstream fallback for:$CLONE"; echo "      run ./patch.sh to re-apply our delta"; }
say "done. sources in $ROOT"
