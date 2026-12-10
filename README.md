# Nomarchy Package Repository

Recipes and tooling for the packages Nomarchy ships in its `[nomarchy]`
pacman repository:

```
https://pkgs1.nomarchy.dev/nomarchy/x86_64/
https://pkgs2.nomarchy.dev/nomarchy/x86_64/   (mirror of pkgs1)
```

- **One repository, no channels.** Every package is published to `[nomarchy]`
  and nowhere else.
- **Architectures:** `x86_64` only. Recipes shared with upstream Nomarchy keep
  their `aarch64` entries to stay close to upstream; nothing builds them.
- **Recipes:** one directory per package in `pkgbuilds/<package>/`, with a
  `PKGBUILD` and `.nomarchy/package.json`.
- **Origin:** a fork of Nomarchy's `nomarchy-pkgs`; see [UPSTREAM.md](UPSTREAM.md).

## Contribute a package

Everything a package PR needs is in `pkgbuilds/<package>/`. No secrets or
access are required. To work locally you need:

- `git`, `bash`, `jq`, `curl` and a `tar` that reads zstd
- Docker or Podman that your user can run, to build. With Docker, a build
  calls `sudo` to fix the ownership of its output.
- on Arch, to check an upstream declaration: Python 3.11+, `vercmp`, `bsdtar`

Questions and problems: open an issue on this repository.

### Add a new package

1. Fork the repository and branch from `main`.
2. Create the recipe:

   ```bash
   bin/add-package my-package --local --scaffold   # Starter PKGBUILD and metadata
   bin/add-package my-package --source aur         # Or import an AUR recipe once
   ```

   An imported recipe is ours from then on; there is no AUR sync. The
   scaffold leaves `pkgdesc` and `url` empty for you to fill.
3. Write `pkgbuilds/my-package/PKGBUILD` to Arch packaging standards.
   - List the architecture it supports in `arch=()`: `x86_64` or `any`. Only
     x86_64 is built.
   - Pin every git source with `#commit=<sha>` or `#tag=<tag>`. An unpinned
     source is rejected; `tests/pinned-sources.sh` checks it locally.
   - Fill the checksums: run `updpkgsums` (from `pacman-contrib`) in the
     package directory. For a git source it leaves a clone of the source
     there; delete it before committing.
   - Extract a vendor archive in `package()` with `bsdtar --no-same-owner`.
     pacman installs the numeric owners a package records, so every file
     must be owned by root. The build fails on any other owner, or on a
     group other than root, tty, ftp or games.
   - Don't use a name Arch already ships: Nomarchy lists Arch's repositories
     above `[nomarchy]`, so such a package is never installed.
     `bin/check-shadowed my-package` checks it.
4. Declare where new releases come from in
   `pkgbuilds/my-package/.nomarchy/package.json`, so updates can be picked up
   with `bin/sync-upstream`. See [docs/upstream-sources.md](docs/upstream-sources.md).

   ```json
   {
     "source": "local",
     "upstream": { "watch": { "github": "owner/project", "pattern": "v(?P<version>[0-9]+(?:\\.[0-9]+)*)" } }
   }
   ```

   Use this `watch` form for a new package. The pattern must match the whole
   tag, so drop the `v` for a project that tags `1.2.3`. A `github` watch
   reads GitHub Releases; for a project that only pushes tags, watch the tags:

   ```json
   "upstream": { "watch": { "git_tags": "https://github.com/owner/project.git", "pattern": "(?P<version>[0-9]+(?:\\.[0-9]+)*)" } }
   ```

   Check that it finds the current release:

   ```bash
   python helpers/upstream-watch.py check pkgbuilds/my-package
   ```

   A working watch on a current recipe prints
   `{"status": "skipped", ..., "reason": "already current"}`.

   If the package should not be updated automatically, set `"sync": false`
   and say why in the PR.
5. Build it:

   ```bash
   bin/build --package my-package --dry-run       # Show the plan
   bin/build --package my-package                 # Build for x86_64
   ```

   `--dry-run` only shows the plan; it does not validate the recipe. The
   package lands unsigned in `build-output/edge/x86_64/`. Install it with
   `pacman -U` to try it.
6. Open a PR against `main` with one package in it. Say what the package
   is, and how you tested it.

### Update or fix an existing package

- **New upstream version:** for a package with an `upstream` declaration,
  `bin/sync-upstream <package>` sets the new `pkgver` and checksums and resets
  `pkgrel` to 1. Otherwise set `pkgver`, run `updpkgsums`, and reset `pkgrel`
  to 1.
- **Packaging change at the same version:** bump `pkgrel`. A published
  filename is never replaced, so a change that keeps the version never
  reaches anyone.
- Never set `epoch` without agreeing it in the PR first; it is permanent.

### What happens to your PR

There is no CI yet. A maintainer reviews the PR, runs the tests that concern
it, builds the package on a workstation and, once the PR is merged, publishes
it as described in [Publish packages](#publish-packages).

Keep a package PR to `pkgbuilds/` and, if you add one, a test under `tests/`.
Changes to `bin/`, `helpers/` or `build/` go in a separate PR.

## Publish packages

Packages are built on the maintainer's workstation and published from the
repository server nomarchs1. Build from an up-to-date `main`: what is
published must be what the recipes on `main` say.

1. **Build** the packages to publish:

   ```bash
   bin/build --package <package> ...              # Unsigned, into build-output/edge/x86_64/
   bin/build --package <package> ... --dry-run    # Show the plan only
   ```

   One run builds the named packages in dependency order, each in a fresh
   container; packages built in the same run resolve as each other's
   dependencies, everything else comes from Arch. A run starts by emptying
   `build-output/edge/x86_64/`; with `NOMARCHY_KEEP_BUILD_WORKSPACE=1` it keeps
   what an earlier run left there, so a series of runs collects its packages
   in one place and later runs can depend on earlier ones. (`edge` in the path
   is a leftover of upstream's builder layout; it has no meaning here.)
2. **Pin the runtime pair**, when `nomarchy` and `nomarchy-settings` should
   move to a newer commit of [nomarchs/nomarchy](https://github.com/nomarchs/nomarchy),
   then build both together (see [Pin nomarchy and nomarchy-settings](#pin-nomarchy-and-nomarchy-settings)):

   ```bash
   bin/nomarchy-pkgs pin --pr                       # main's tip, as a PR
   bin/build --package nomarchy nomarchy-settings
   ```

3. **Publish** on nomarchs1: copy the built `*.pkg.tar.zst` files there and
   run `nomarchy-publish`. It signs each package with the Nomarchy key, adds
   it to the `nomarchy` database with `repo-add -s`, and syncs the result to
   the second mirror. The server side is documented in the private hosting
   repository `nomarchs/hosting`, in `nomarchs1/veroeffentlichen.md`.
4. **Check** that the version is live (see
   [Check that a version is live](#check-that-a-version-is-live)).

Automation (CI builds of PRs, scheduled upstream and rebuild syncs, publishing
on merge) comes later; until then every step above runs by hand.

Rules:

- **Never reuse a published filename for different bytes.** Clients and
  mirrors keep the file they have. Bump `pkgrel` instead.
- **Publish `nomarchy` and `nomarchy-settings` together.** `nomarchy` depends on
  the exact `nomarchy-settings` version built from the same commit.
- **Check after publishing.** Confirm the package and version are in the
  database on both mirrors.

## Maintainer tasks

### Pin nomarchy and nomarchy-settings

`nomarchy` and `nomarchy-settings` build the same commit of
[nomarchs/nomarchy](https://github.com/nomarchs/nomarchy) and always carry
identical `_tag`, `_commit`, `pkgver`, `pkgrel` and `sha256sums`.
`bin/nomarchy-pkgs pin` rewrites both:

```bash
bin/nomarchy-pkgs pin --dry-run              # main's tip: show the diff, write nothing
bin/nomarchy-pkgs pin <commit|branch|tag>    # Rewrite both PKGBUILDs in the working tree
bin/nomarchy-pkgs pin <ref> --commit         # ... and commit them
bin/nomarchy-pkgs pin <ref> --pr             # ... push a branch (runtime-<short> when on main) and open a PR
bin/nomarchy-pkgs pin --rebuild              # Same commit again: bump pkgrel
```

The version comes from the release tags `v*` of nomarchs/nomarchy: `tag` is
`git describe --tags --abbrev=0 --match 'v*' <commit>`, `N` is
`git rev-list --count <tag>..<commit>` and `short` the first seven characters
of the commit. On a tag the version is the tag without its `v` (`0.1.0rc2`) and
`_tag` names the tag; between releases it is `<tag without v>.r<N>.g<short>`
(`0.1.0rc1.r12.gabc1234`) and `_tag` is empty. Pre-release tags carry no
separator (`v0.1.0rc2`, not `v0.1.0-rc2`), so pacman sorts
`0.1.0rc1.r12.gabc1234` before `0.1.0rc2` and `0.1.0rc2` before `0.1.0`; a tag
in another form is refused. A new commit resets `pkgrel` to 1, and a version
that does not sort after the current one is refused. The checksum of the git source comes from
`makepkg -g`; the clone it needs is cached in `.srcdest/`. Without `--pr`
nothing is pushed.

### Check that a version is live

What the recipe says (`<recipe>` is the directory name under `pkgbuilds/`), and
what each mirror serves. A database lists every package as
`<name>-<version>/`:

```bash
(cd pkgbuilds/<recipe> && makepkg --printsrcinfo | grep -E '^\s*(epoch|pkgver|pkgrel) =')

for mirror in pkgs1 pkgs2; do
  db=$(curl -fsSL "https://$mirror.nomarchy.dev/nomarchy/x86_64/nomarchy.db" | bsdtar -tf - 2>/dev/null)
  if [[ -z $db ]]; then found="COULD NOT READ THE DATABASE"
  else found=$(awk -F/ -v p="<package>" '{n=$1; sub(/-[^-]+-[^-]+$/, "", n)} n==p && $2=="" {print $1}' <<<"$db"); fi
  printf '%-6s %s\n' "$mirror" "${found:-not published}"
done
```

`<package>` here is the package name, which for a split package is not always
the recipe directory. List the whole repository:

```bash
curl -fsSL https://pkgs1.nomarchy.dev/nomarchy/x86_64/nomarchy.db | bsdtar -tf - | grep '/$'
```

### Retire a package

Delete `pkgbuilds/<package>/` in a PR and merge it. Removing its entries
from the published database is done on nomarchs1 (see the hosting guide).

### Upstream updates and rebuilds

Both run by hand for now; open a PR with what they change.

```bash
bin/sync-upstream                        # Every package with an upstream declaration
bin/sync-upstream <package> ...          # Only these
bin/sync-rebuilds                        # Bump pkgrel where a rebuild_on dependency moved
```

`bin/sync-rebuilds` checks each bump against the version published in
`[nomarchy]`. Details: [docs/upstream-sources.md](docs/upstream-sources.md),
[docs/rebuild-triggers.md](docs/rebuild-triggers.md).

### Tests

Each file in `tests/` runs on its own (`bash tests/<name>.sh`,
`python3 tests/<name>.py`, `node --test tests/<name>.cjs`). Some need an Arch
host (makepkg, repo-add, pacman); `tests/build-isolation.sh` needs Docker or
Podman and the builder image. The tools carry their own self-tests:
`bin/nomarchy-pkgs self-test`, `bin/sync-rebuilds --self-test` and
`bin/sync-upstream self-test`.

## Package metadata

`pkgbuilds/<package>/.nomarchy/package.json`:

```json
{ "source": "local" }
{ "source": "local", "upstream": { "watch": { "github": "abenz1267/walker", "pattern": "v(?P<version>[0-9]+(?:\\.[0-9]+)*)" } } }
```

| Field | Meaning |
|---|---|
| `source` | Always `local`. |
| `upstream` | Where releases come from. Mutually exclusive with an `.nomarchy/upstream.sh` hook. |
| `min_release_age` | Hold a new upstream release back this long (`"24h"`, `"2d"`). A release whose age cannot be proven fails the sync. |
| `auto_merge` | `true` puts the package in `bin/sync-upstream`'s `auto-merge` lane (`--lane`), meant for an hourly sync. Needs an upstream declaration. |
| `release_ring` | `fast` is upstream's channel setting. With one repository it changes nothing about publishing; it is kept so shared recipes stay close to upstream, and it still cannot be combined with `rebuild_on`. |
| `pinned` | Version is set by `bin/nomarchy-pkgs pin`. Used by `nomarchy` and `nomarchy-settings`. |
| `rebuild_on` | Packages whose version change forces a rebuild of this one. |
| `rebuilt_against` | Written by `bin/sync-rebuilds`. Don't edit. |
| `skip_build` | Leaves the package out of an unscoped `bin/build`; `--package` still builds it. |
| `sync` | `false` holds the package out of upstream updates, with or without an `upstream` declaration. |
| `origin` | Where an imported recipe came from. Informational. |

## Layout

```
pkgbuilds/<package>/           Recipe: PKGBUILD and .nomarchy/package.json
bin/                           Build, pin and sync tooling
build/                         Builder image and the in-container build script
helpers/                       Shell and Python shared by bin/
release/shadowed-packages.txt  Names shared with Arch, each with its reason
tests/                         Tests
docs/                          Reference
ci/                            Upstream's x86_64 builder pool; not used by Nomarchy yet
```

## More

- [docs/builds.md](docs/builds.md): dependency order, isolation, builder images
- [docs/upstream-sources.md](docs/upstream-sources.md): declaring upstream releases
- [docs/rebuild-triggers.md](docs/rebuild-triggers.md): rebuilding when a dependency moves
