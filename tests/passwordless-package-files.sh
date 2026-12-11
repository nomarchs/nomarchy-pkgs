#!/bin/bash
# Build both pairs from a synthetic source tree: the sudo grant command, its
# library, boot cleanup and revocation hook ship from settings, and no path
# ships from both packages, which pacman would refuse to install together.
# The stable pair also builds older pinned sources, which predate the hook and
# keep the grant command in the runtime.
set -euo pipefail

BUILD_ROOT=$(realpath "${BASH_SOURCE[0]%/*}/..")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fixture=$scratch/src/nomarchy

mapfile -t files < "$BUILD_ROOT/tests/fixtures/settings-source-files"
files+=(
  bin/nomarchy-update
  default/libalpm/hooks/00-nomarchy-update-guard.hook
  default/libalpm/hooks/10-nomarchy-hyprland-reload-pause.hook
  default/libalpm/hooks/90-nomarchy-hyprland-reload-resume.hook
  install/nomarchy-base.packages
  themes/fixture/colors.toml
  migrations/1788163635.sh
  shell/shell.qml
  version
)
for path in "${files[@]}"; do
  mkdir -p "$(dirname "$fixture/$path")"
  printf 'fixture for %s\n' "$path" > "$fixture/$path"
done
# The aarch64 recipe parses the HOOKS line.
cp "$BUILD_ROOT/tests/fixtures/settings-boot/nomarchy_hooks-v4.0.4.conf" "$fixture/etc/mkinitcpio.conf.d/nomarchy_hooks.conf"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

hook=usr/share/libalpm/hooks/05-nomarchy-passwordless-revoke.hook
boot_cleanup=etc/tmpfiles.d/nomarchy-nopasswd-sudo.conf

build_recipe() { # build_recipe <recipe> <arch> <source> <output name>
  (
    export CARCH=$2 NOMARCHY_SRC=$3
    export srcdir=${3%/nomarchy} pkgdir=$scratch/$4
    backup=()
    # shellcheck disable=SC1090 # Exercise each recipe's actual package function.
    source "$BUILD_ROOT/pkgbuilds/$1/PKGBUILD"
    package
    printf '%s\n' "${depends[@]}" >"$scratch/$4.depends"
    printf '%s\n' "${provides[@]}" >"$scratch/$4.provides"
  ) >/dev/null
}

assert_disjoint() { # assert_disjoint <arch> <runtime output> <settings output>
  local overlap
  overlap=$(comm -12 <(cd "$scratch/$2-$1" && find . ! -type d | sort) <(cd "$scratch/$3-$1" && find . ! -type d | sort))
  [[ -z $overlap ]] || fail "$1: shipped by both $2 and $3:"$'\n'"$overlap"
}

for pair in nomarchy:nomarchy-settings; do
  runtime_recipe=${pair%%:*} settings_recipe=${pair#*:}

  # The scriptlets are what clear the hook's marker, and
  # passwordless-package-lifecycle.py only tests the file, not that it ships.
  registered=$(CARCH=x86_64 && source "$BUILD_ROOT/pkgbuilds/$settings_recipe/PKGBUILD" && echo "${install:-}")
  [[ $registered == "$settings_recipe.install" ]] ||
    fail "$settings_recipe does not register $settings_recipe.install"

  # The runtime needs the library settings provides, but only once installed:
  # the per-package builds resolve the top-level depends against what the
  # repository already publishes.
  build_depends=$(CARCH=x86_64 && source "$BUILD_ROOT/pkgbuilds/$runtime_recipe/PKGBUILD" && printf '%s\n' "${depends[@]}")
  ! grep -Fxq nomarchy-security-functions <<<"$build_depends" ||
    fail "$runtime_recipe asks for nomarchy-security-functions before building, which a published settings may not provide"

  for target_arch in x86_64 aarch64; do
    for recipe in "$runtime_recipe" "$settings_recipe"; do
      build_recipe "$recipe" "$target_arch" "$fixture" "$recipe-$target_arch"
    done
    runtime=$scratch/$runtime_recipe-$target_arch
    settings=$scratch/$settings_recipe-$target_arch

    for helper in nomarchy-sudo-passwordless nomarchy-security-functions; do
      cmp -s "$fixture/bin/$helper" "$settings/usr/bin/$helper" && [[ -x $settings/usr/bin/$helper ]] ||
        fail "$target_arch: $settings_recipe does not ship /usr/bin/$helper"
      [[ $(readlink "$settings/usr/share/nomarchy/bin/$helper") == "/usr/bin/$helper" ]] ||
        fail "$target_arch: $settings_recipe does not link /usr/share/nomarchy/bin/$helper"
    done
    cmp -s "$fixture/default/libalpm/hooks/05-nomarchy-passwordless-revoke.hook" "$settings/$hook" &&
      [[ $(stat -c %a "$settings/$hook") == 644 ]] ||
      fail "$target_arch: $settings_recipe does not ship /$hook"
    cmp -s "$fixture/$boot_cleanup" "$settings/$boot_cleanup" ||
      fail "$target_arch: $settings_recipe does not ship /$boot_cleanup"
    [[ -x $runtime/usr/bin/nomarchy-update && -f $runtime/usr/share/libalpm/hooks/00-nomarchy-update-guard.hook ]] ||
      fail "$target_arch: $runtime_recipe lost its own commands or hooks"
    grep -Fxq nomarchy-security-functions "$runtime.depends" ||
      fail "$target_arch: the $runtime_recipe package does not require nomarchy-security-functions"
    grep -Fxq nomarchy-security-functions "$settings.provides" ||
      fail "$target_arch: the $settings_recipe package does not provide nomarchy-security-functions"

    assert_disjoint "$target_arch" "$runtime_recipe" "$settings_recipe"
    echo "PASS: $target_arch: $settings_recipe owns the sudo grant lifecycle and shares no file with $runtime_recipe"
  done
done

# An older pinned source (v4.0.6) has the grant command but no library or
# revocation hook: the stable runtime keeps shipping it, and settings neither
# takes it over nor provides the library.
legacy=$scratch/legacy/nomarchy
mkdir -p "$(dirname "$legacy")"
cp -a "$fixture" "$legacy"
rm "$legacy/bin/nomarchy-security-functions" "$legacy/default/libalpm/hooks/05-nomarchy-passwordless-revoke.hook"
for target_arch in x86_64 aarch64; do
  for recipe in nomarchy nomarchy-settings; do
    build_recipe "$recipe" "$target_arch" "$legacy" "legacy-$recipe-$target_arch"
  done
  runtime=$scratch/legacy-nomarchy-$target_arch
  settings=$scratch/legacy-nomarchy-settings-$target_arch

  cmp -s "$legacy/bin/nomarchy-sudo-passwordless" "$runtime/usr/bin/nomarchy-sudo-passwordless" ||
    fail "$target_arch: nomarchy dropped nomarchy-sudo-passwordless for a source that predates the hook"
  [[ ! -e $settings/usr/bin/nomarchy-sudo-passwordless && ! -e $settings/$hook ]] ||
    fail "$target_arch: nomarchy-settings took over the grant command from a source that predates the hook"
  ! grep -Fxq nomarchy-security-functions "$runtime.depends" ||
    fail "$target_arch: nomarchy requires nomarchy-security-functions from a source that does not ship it"
  ! grep -Fxq nomarchy-security-functions "$settings.provides" ||
    fail "$target_arch: nomarchy-settings provides nomarchy-security-functions from a source that does not ship it"

  assert_disjoint "$target_arch" legacy-nomarchy legacy-nomarchy-settings
  echo "PASS: $target_arch: a source that predates the hook keeps the grant command in nomarchy"
done
