# Rebuild triggers

```bash
bin/sync-rebuilds                       # Bump every package whose dependencies moved
bin/sync-rebuilds quickshell-git        # Update specific packages
bin/sync-rebuilds --self-test           # Run the regression tests
```

Some packages have to be rebuilt when something they link against changes, even though nothing in their own source moved. A Qt private-API consumer is the usual case: `Qt_6_PRIVATE_API` symbols are not covered by the soname, so a qt6-base point release can leave an installed binary unable to resolve a symbol at startup, and pacman upgrades Qt out from under it because the dependency is unversioned. The package still builds from the same git commit, so its version alone would not trigger a rebuild.

A package names those dependencies in `.nomarchy/package.json`:

```json
{ "source": "local", "rebuild_on": ["qt6-base", "qt6-declarative", "qt6-wayland"] }
```

`bin/sync-rebuilds` reads each named package's version from the official
repositories for every architecture the repository is built for (`CI_ARCHES`
in `helpers/paths.sh`, x86_64 only) that the package supports and compares it
to `rebuilt_against`. Records are kept per architecture; recipes shared with
upstream may still carry an `aarch64` record, which is accepted and left
alone. pkgrel is bumped when any recorded version moves; the bump goes to
`main` in a PR, and the package is then built and published like any other.

The bump is the point of the command, and it has to land in git rather than in the builder. A rebuild that reuses the published version string produces a package pacman will never offer anyone, so rebuilding without a version change would ship nothing. Bumping pkgrel needs no other change: once the bump is merged, building and publishing the package ships the rebuild.

The bumped version is checked against the published one as well as the checked-in one, and refused when pacman would not order it higher. The published version comes from the `[nomarchy]` database at `https://pkgs1.nomarchy.dev/nomarchy/<arch>/nomarchy.db`; `NOMARCHY_PUBLISHED_BASE_URL=https://pkgs2.nomarchy.dev` reads the mirror instead. The checked-in version is not the floor; what a user already has is, and a checkout that has fallen behind the repository can otherwise be bumped to something that loses to the package it means to replace. That check is skipped with a warning when the published database cannot be read.

Versions are read from the local pacman database, so the command runs on Arch
(or in an Arch container) with synced databases. Testing and staging repositories do not count. A legacy flat `rebuilt_against` record is
read as x86_64 and is migrated naturally the next time a rebuild is needed.

A dependency this repository carries for an architecture (a recipe here that builds for it) is not in Arch's repositories (`bin/check-shadowed` refuses an unlisted shadow), so its version is the recipe's. It counts only once `[nomarchy]` publishes that version: until then users still have the previous one, so dependents are left alone for that run.

## Running it

There is no scheduled run yet. Run `bin/sync-rebuilds` on the workstation now
and then (and after Qt or Hyprland updates in Arch), and open a PR with what it
bumps. A sync workflow can take this over once Nomarchy has CI.
