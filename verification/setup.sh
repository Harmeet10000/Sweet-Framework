#!/usr/bin/env bash
# Separate verifier cache. No system installs or changes to Sweet's toolchain.
set -euo pipefail
mode=${1:-all}
case "$mode" in tlc|lean|z3|all) ;; *) echo "usage: bash setup.sh [tlc|lean|z3|all]" >&2; exit 2;; esac
cache="${XDG_CACHE_HOME:-$HOME/.cache}/sweet-formal"
mkdir -p "$cache"
cd "$cache"
tmp=$(mktemp -d .setup.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
fetch() {
    local file=$1 sha=$2 url=$3
    if [[ ! -f "$file" ]]; then
        curl -fLsS --retry 2 --connect-timeout 20 --max-time 1800 "$url" -o "$tmp/$file"
        echo "$sha  $tmp/$file" | sha256sum --check -
        mv "$tmp/$file" "$file"
    fi
    echo "$sha  $file" | sha256sum --check -
}
if [[ "$mode" == tlc || "$mode" == all ]]; then
    command -v java >/dev/null || { echo 'Install a JDK first' >&2; exit 2; }
    fetch tla2tools-1.7.4.jar 936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88 \
        https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
fi
if [[ "$mode" == lean || "$mode" == all ]]; then
    [[ "$(uname -sm)" == "Linux x86_64" ]] || { echo 'Lean setup requires Linux x86_64' >&2; exit 2; }
    lean=lean-4.22.0-linux
    fetch "$lean.tar.zst" 85097a4d659fe388193a5efb0c413b880e101f1290cc41d00eb60847b18f064e \
        "https://github.com/leanprover/lean4/releases/download/v4.22.0/$lean.tar.zst"
    if [[ ! -d "$lean" ]]; then
        tar --zstd -xf "$lean.tar.zst" -C "$tmp"
        mv "$tmp/$lean" "$lean"
    fi
    "$lean/bin/lean" --version
fi
if [[ "$mode" == z3 || "$mode" == all ]]; then
    solver=z3-4.15.4-x64-glibc-2.39
    fetch "$solver.zip" a41b690e89c343931471506cdc6d957b6044a200fd2d240cc017432afdff7d3e \
        "https://github.com/Z3Prover/z3/releases/download/z3-4.15.4/$solver.zip"
    unzip -qp "$solver.zip" "$solver/bin/z3" > "$tmp/z3"
    chmod 755 "$tmp/z3"
    mv "$tmp/z3" z3-4.15.4
    ./z3-4.15.4 --version
fi
