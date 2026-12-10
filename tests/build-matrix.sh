#!/bin/bash
# Self-test for the build matrix: only x86_64 is built, even for recipes that
# still list aarch64, and every entry names its runner (package_runner).
set -euo pipefail
ROOT=$(realpath "${BASH_SOURCE[0]%/*}/..")
BUILD_ROOT="$ROOT"
source "$ROOT/helpers/paths.sh"
source "$ROOT/helpers/package-metadata.sh"
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; exit 1; }

DROPLET='["self-hosted","omarchy-builder"]'

for package in linux-omarchy omarchy-settings gliff hyprland nvidia-open-dkms; do
  got=$(package_runner "$package" x86_64)
  [[ $got == "$DROPLET" ]] || fail "$package builds on $got, expected $DROPLET"
done
pass "every package builds on the droplet pool"

# Each value has to be what runs-on takes: a JSON list of labels.
jq -e 'type == "array" and length > 0 and all(type == "string")' <<<"$DROPLET" >/dev/null || fail "not a list of labels: $DROPLET"
pass "the runner is a JSON list of labels"

# omarchy-settings still lists aarch64; ath12k-board-fallback is arch=any.
matrix=$("$ROOT/bin/build-matrix" omarchy-settings ath12k-board-fallback)
[[ $(jq -c '[.include[].arch] | unique' <<<"$matrix") == '["x86_64"]' ]] || fail "matrix builds more than x86_64: $matrix"
[[ $(jq -c '[.include[].publish_arches] | unique' <<<"$matrix") == '["x86_64"]' ]] || fail "matrix publishes more than x86_64: $matrix"
[[ $(jq '.include | length' <<<"$matrix") -eq 2 ]] || fail "matrix: $matrix"
pass "a recipe that lists aarch64 builds and publishes only x86_64"

while read -r package arch runner; do
  [[ $runner == "$(package_runner "$package" "$arch")" ]] || fail "matrix entry $package $arch has runner $runner"
done < <(jq -r '.include[] | "\(.package) \(.arch) \(.runner)"' <<<"$matrix")
pass "bin/build-matrix puts the runner on every entry"

"$ROOT/bin/build-matrix" --arch aarch64 omarchy-settings >/dev/null 2>&1 && fail "build-matrix accepted --arch aarch64"
pass "build-matrix refuses aarch64"
