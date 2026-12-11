# How a package builds

`bin/build` is the one builder: every package Nomarchy publishes is built
with it on a maintainer's workstation.

## Dependency resolution

Within one `bin/build` run, the build system handles dependencies between the
packages it was asked to build. Everything else resolves from Arch's
repositories: the builder does not read the published `[nomarchy]`
repository, so a package that depends on another one built here is built in
the same run, or in a later run with `NOMARCHY_KEEP_BUILD_WORKSPACE=1` that
keeps the earlier run's output.

1. Plans dependency order once, including `depends`, `makedepends`,
   `checkdepends`, and their architecture-specific arrays.
2. Builds each package in a fresh container. Installed packages and changes
   to the container's system files cannot carry over to the next build.
3. Shares successful artifacts through the temporary `[nomarchy-build]` repo,
   installing newly built prerequisites in each consumer's container.
4. Blocks consumers of a failed prerequisite while continuing independent
   builds.

Isolation also lets packages that conflict with each other build in the same
run, each in its own container.

Pacman downloads are cached under `cache/pacman/<channel>/<arch>/` across
containers and runs. The installed package database is never shared. Each
container updates its base system before resolving build dependencies, so a
cached builder image cannot cause a partial system upgrade. The existing
`NOMARCHY_KEEP_BUILD_WORKSPACE`, `NOMARCHY_SKIP_BUILDER_IMAGE`, and
`NOMARCHY_DEFER_RUNTIME_DEPS` flags retain their behavior.

`tests/build-isolation.sh` exercises conflicting package pairs, failed
prerequisites, resumed builds, cache replacement, and deferred dependencies
using real containers and pacman transactions. It uses the prepared builder
image, or an image named by `TEST_BUILDER_IMAGE`, such as the small fixture
image `tests/build-isolation.Dockerfile` builds.

## Builder images

`bin/build` builds its image, `nomarchy-pkg-builder:latest-x86_64-edge`, from
`build/` before every run (layer-cached, so an unchanged `build/` costs little).
`NOMARCHY_SKIP_BUILDER_IMAGE=1` uses the image already present instead, and
`bin/clean-docker` removes the images and the build cache to force a fresh one.

`bin/builder-image` builds a reusable image whose compatibility key contains
the architecture, mirror, and a hash of the entire `build/` context, including
executable bits and symlink targets but excluding checkout timestamps and
ownership. This deliberately invalidates images when mounted build scripts
change too. `v1` identifies the image build contract; change it if the
invocation or compatibility rules change. `--fresh` adds `--pull --no-cache`
so an unchanged Dockerfile still picks up fresh Arch packages.

To build and test a candidate locally:

```bash
bin/builder-image key --arch x86_64 --mirror edge
bin/builder-image build --arch x86_64 --mirror edge --tag builder-candidate:test --fresh
CONTAINER_ENGINE=docker TEST_BUILDER_IMAGE=builder-candidate:test tests/build-isolation.sh
```

Upstream refreshed and published these images daily from a workflow; Nomarchy
has no registry image yet.
