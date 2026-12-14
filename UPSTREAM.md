# Upstream

Dolerite ISO started from a snapshot of the Omarchy ISO builder. The
upstream history was not imported.

| | |
|---|---|
| Repository | <https://github.com/omacom/omarchy-iso> |
| Commit | `d5136a69782c00fe8d53fc98e4f3a990447d4840` |
| Commit date | 2026-11-05 02:06:56 UTC |

There is no matching tag upstream. This is the last commit before the tag
`v4.5.0` in `omacom/omarchy` (2026-11-05 02:48:30 UTC).

## Changes made during the import

- Removed `.github/workflows/`, because the workflows publish to upstream's
  infrastructure.
- `archiso` stays a Git submodule (GPL-3.0) at the same commit as upstream:
  `424e78130db2af6c1ceb55b442d7914b1109ff2b`.
- Added the Dolerite copyright line to [LICENSE](LICENSE). The upstream
  copyright notice stays.

## Earlier name

Until 2026-12-14 the project was called Nomarchy: this repository was
`nomarchs/nomarchy-iso` and the ISOs were named `nomarchy-<version>.iso` on
`iso.nomarchy.dev` and `iso2.nomarchy.dev`. Releases up to `v0.1.0rc2` carry
that name.
