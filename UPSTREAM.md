# Upstream

Nomarchy packages started from a snapshot of the Omarchy package
repository. The upstream history was not imported.

| | |
|---|---|
| Repository | <https://github.com/omacom/omarchy-pkgs> |
| Commit | `9043460ca583d8f012c75f2321bfc0f39cb3649e` ("Release omarchy 4.5.0") |
| Commit date | 2026-11-05 00:46:30 UTC |

There is no matching tag upstream. This is the commit that released the
`omarchy` 4.5.0 package, matching the tag `v4.5.0` in `omacom/omarchy`.

## Changes made during the import

- Removed `.github/workflows/`, because the workflows publish to upstream's
  infrastructure.
- Added the Nomarchy copyright line to [LICENSE](LICENSE). The upstream
  copyright notice stays.

Each `PKGBUILD` is covered by [LICENSE](LICENSE). The packaged software keeps
its own license, as declared in `license=()` of each `PKGBUILD`.
