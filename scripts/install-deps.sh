#!/usr/bin/env bash
# Runtime installation only. Verification tools have a separate opt-in setup.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -sm)" != "Linux x86_64" ]]; then
    echo 'SW302: Sweet currently supports linux-64 only' >&2
    exit 2
fi
pixi install --locked
pixi run --locked mojo --version
pixi run --locked build-sweet
printf 'Native CLI built at %s/build/sweet\n' "$PWD"
