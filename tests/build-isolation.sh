#!/bin/bash
# Integration regression: uses real containers, makepkg, repo-add and pacman.
# Requires the normal builder image (or TEST_BUILDER_IMAGE) for this platform.
set -euo pipefail

BUILD_ROOT=$(realpath "${BASH_SOURCE[0]%/*}/..")
source "$BUILD_ROOT/helpers/message-helpers.sh"
source "$BUILD_ROOT/helpers/docker-helpers.sh"
check_engine
TEST_ARCH=x86_64
TEST_BUILDER_IMAGE=${TEST_BUILDER_IMAGE:-nomarchy-pkg-builder:latest-$TEST_ARCH-edge}
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/pkgbuilds" "$TEST_ROOT/build-output/edge/$TEST_ARCH"
cp "$BUILD_ROOT/bin/build" "$TEST_ROOT/bin/"
cp -r "$BUILD_ROOT/build" "$BUILD_ROOT/helpers" "$TEST_ROOT/"
# No external verification keys are needed for source-free fixtures.
: > "$TEST_ROOT/build/gpg-keys.txt"

# The runner expects the normal image tag. Use an engine wrapper to select
# the supplied test image without overwriting an operator's builder image.
TEST_ENGINE=$(command -v "$CONTAINER_ENGINE")
mkdir "$TEST_ROOT/engine"
cat > "$TEST_ROOT/engine/$CONTAINER_ENGINE" <<'ENGINE'
#!/bin/bash
args=("$@")
for index in "${!args[@]}"; do
  if [[ "${args[$index]}" == nomarchy-pkg-builder:latest-* ]]; then
    args[$index]="$TEST_BUILDER_IMAGE"
  fi
done
exec "$TEST_ENGINE" "${args[@]}"
ENGINE
chmod +x "$TEST_ROOT/engine/$CONTAINER_ENGINE"
export TEST_ENGINE TEST_BUILDER_IMAGE
export PATH="$TEST_ROOT/engine:$PATH"
export NOMARCHY_SKIP_BUILDER_IMAGE=1
unset NOMARCHY_RC_PINS NOMARCHY_DEFER_RUNTIME_DEPS NOMARCHY_KEEP_BUILD_WORKSPACE

fixture() {
  local name=$1 metadata=$2
  mkdir -p "$TEST_ROOT/pkgbuilds/$name/.nomarchy"
  printf '{"source":"local"}\n' > "$TEST_ROOT/pkgbuilds/$name/.nomarchy/package.json"
  cat > "$TEST_ROOT/pkgbuilds/$name/PKGBUILD" <<EOF
pkgname=$name
pkgver=1
pkgrel=1
arch=('x86_64' 'aarch64')
pkgdesc='Build isolation regression fixture'
license=('MIT')
options=('!debug')
$metadata
package() {
  [[ ! -e /tmp/nomarchy-build-contamination ]] || return 1
  touch /tmp/nomarchy-build-contamination
  install -Dm644 /dev/null "\$pkgdir/usr/share/build-isolation/\$pkgname"
}
EOF
}

run_build() {
  "$TEST_ROOT/bin/build" --arch "$TEST_ARCH" --package "$@"
}

# Exercise keyring population even if the image's keyring package is current.
fixture keyring ''
cat >> "$TEST_ROOT/pkgbuilds/keyring/PKGBUILD" <<'EOF'
check() { sudo pacman-key --populate archlinux; }
EOF
run_build keyring > "$TEST_ROOT/keyring.log" 2>&1 || {
  cat "$TEST_ROOT/keyring.log"
  exit 1
}
printf 'PASS: keyring population works without a private key in the image\n'

fixture nomarchy-settings ''
fixture nomarchy "depends=('nomarchy-settings=1')"
fixture nomarchy-settings-dev "provides=('nomarchy-settings'); conflicts=('nomarchy-settings')"
fixture nomarchy-dev "depends=('nomarchy-settings-dev'); provides=('nomarchy'); conflicts=('nomarchy')"
fixture flea "depends=('nomarchy')"

# Both pairs and their consumer in one run. Every package also leaves a
# /tmp marker: even non-package filesystem changes must stay isolated.
run_build nomarchy-settings nomarchy-settings-dev nomarchy nomarchy-dev flea > "$TEST_ROOT/pairs.log" 2>&1 || {
  cat "$TEST_ROOT/pairs.log"
  exit 1
}
for package in flea nomarchy nomarchy-dev nomarchy-settings nomarchy-settings-dev; do
  compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/$package-1-1-*.pkg.tar.zst" >/dev/null
done
printf 'PASS: release/dev pairs and Flea build together in isolated roots\n'

# Test-only and architecture-specific dependencies must precede consumers.
# Failure must block both direct and transitive consumers, while an
# unrelated package still builds in a clean container.
fixture broken ''
cat >> "$TEST_ROOT/pkgbuilds/broken/PKGBUILD" <<'EOF'
prepare() { touch /tmp/nomarchy-build-contamination; return 1; }
EOF
fixture consumer "checkdepends_${TEST_ARCH}=('broken')"
fixture transitive "makedepends=('consumer')"
fixture independent ''
failure_status=0
NOMARCHY_BUILD_RESULT_DIR="$TEST_ROOT/results" run_build transitive consumer broken independent > "$TEST_ROOT/failure.log" 2>&1 || failure_status=$?
if [[ "$failure_status" != 2 ]]; then
  cat "$TEST_ROOT/failure.log"
  echo "FAIL: expected completed package failure (2), got $failure_status" >&2
  exit 1
fi
[[ -f "$TEST_ROOT/results/complete" ]]
[[ $(cat "$TEST_ROOT/results/failed") == broken ]]
[[ $(cat "$TEST_ROOT/results/blocked") == $'transitive\nconsumer' || $(cat "$TEST_ROOT/results/blocked") == $'consumer\ntransitive' ]]
[[ $(cat "$TEST_ROOT/results/artifacts") == "independent-1-1-$TEST_ARCH.pkg.tar.zst" ]]
grep -q 'consumer blocked by unsuccessful dependency: broken' "$TEST_ROOT/failure.log"
grep -q 'transitive blocked by unsuccessful dependency: consumer' "$TEST_ROOT/failure.log"
compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/independent-1-1-*.pkg.tar.zst" >/dev/null
if compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/consumer-*.pkg.tar.zst" >/dev/null; then
  echo 'FAIL: consumer of a failed prerequisite was built' >&2
  exit 1
fi
printf 'PASS: failed prerequisite blocks consumers; independent build remains clean\n'

# A later job can resolve dependencies from artifacts kept by the caller.
# Make consumer depend on the already staged fixture without selecting it.
sed -i "s/^checkdepends_.*/depends=('independent')/" "$TEST_ROOT/pkgbuilds/consumer/PKGBUILD"
NOMARCHY_KEEP_BUILD_WORKSPACE=1 run_build consumer > "$TEST_ROOT/seeded.log" 2>&1 || {
  cat "$TEST_ROOT/seeded.log"
  exit 1
}
compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/consumer-1-1-*.pkg.tar.zst" >/dev/null
printf 'PASS: kept workspace supplies dependencies to a later isolated build\n'

# A rebuild may keep its filename while changing its bytes. Pacman's shared
# cache must not hide the replacement artifact from the next consumer.
cat >> "$TEST_ROOT/pkgbuilds/independent/PKGBUILD" <<'EOF'
package() {
  install -Dm644 /dev/null "$pkgdir/usr/share/build-isolation/independent"
  echo replacement > "$pkgdir/usr/share/build-isolation/independent"
}
EOF
cat >> "$TEST_ROOT/pkgbuilds/consumer/PKGBUILD" <<'EOF'
check() { [[ $(cat /usr/share/build-isolation/independent) == replacement ]]; }
EOF
NOMARCHY_KEEP_BUILD_WORKSPACE=1 run_build independent consumer > "$TEST_ROOT/rebuilt.log" 2>&1 || {
  cat "$TEST_ROOT/rebuilt.log"
  exit 1
}
printf 'PASS: rebuilt artifacts supersede cached packages with the same filename\n'

# CI's deferred pair mode still accepts the complete request although each
# half now builds in its own container. An unavailable runtime dependency
# proves it was deferred; build/test dependencies still use pacman normally.
sed -i "s/^depends=.*/depends=('nomarchy-settings-dev' 'unavailable-runtime-fixture')/" "$TEST_ROOT/pkgbuilds/nomarchy-dev/PKGBUILD"
NOMARCHY_DEFER_RUNTIME_DEPS=true run_build nomarchy-dev nomarchy-settings-dev > "$TEST_ROOT/deferred.log" 2>&1 || {
  cat "$TEST_ROOT/deferred.log"
  exit 1
}
compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/nomarchy-dev-1-1-*.pkg.tar.zst" >/dev/null
printf 'PASS: deferred pair mode works across isolated containers\n'

# pacman installs the owners a package records, so a file left owned by a
# build machine's uid must stop the build before it reaches the output.
fixture runner-owned ''
cat >> "$TEST_ROOT/pkgbuilds/runner-owned/PKGBUILD" <<'EOF'
package() {
  install -Dm755 /dev/null "$pkgdir/opt/runner-owned/app"
  chown -R 1001:1001 "$pkgdir/opt/runner-owned"
}
EOF
owner_status=0
NOMARCHY_BUILD_RESULT_DIR="$TEST_ROOT/owner-results" run_build runner-owned > "$TEST_ROOT/owner.log" 2>&1 || owner_status=$?
if (( owner_status != 2 )); then
  cat "$TEST_ROOT/owner.log"
  echo "FAIL: expected a refused package (2), got $owner_status" >&2
  exit 1
fi
[[ $(cat "$TEST_ROOT/owner-results/failed") == "runner-owned" ]]
grep -q 'files that pacman would install with a non-root owner' "$TEST_ROOT/owner.log"
if compgen -G "$TEST_ROOT/build-output/edge/$TEST_ARCH/runner-owned-*.pkg.tar.zst" >/dev/null; then
  echo 'FAIL: a package with a uid 1001 file reached the build output' >&2
  exit 1
fi
printf 'PASS: a package with a file owned by uid 1001 never reaches the output\n'

fixture excluded ''
sed -i "s/^arch=.*/arch=('aarch64')/" "$TEST_ROOT/pkgbuilds/excluded/PKGBUILD"
run_build excluded > "$TEST_ROOT/empty.log" 2>&1 || { cat "$TEST_ROOT/empty.log"; exit 1; }
grep -q 'Total packages: 0' "$TEST_ROOT/empty.log"
if grep -q 'in a fresh container' "$TEST_ROOT/empty.log"; then
  echo 'FAIL: an excluded package started a build container' >&2
  exit 1
fi
printf 'PASS: empty plans finish without starting a package build\n'
