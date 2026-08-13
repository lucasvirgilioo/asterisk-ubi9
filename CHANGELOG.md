# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Project versioning is independent of the Asterisk version each image ships.
The image matrix built by a given release is listed under each entry.

## [1.2.0] - 2026-08-12

### Added
- **ODBC and PostgreSQL support.** The build stage installs `unixODBC-devel`
  and `libpq-devel`, `./configure` runs with `--with-odbc` and
  `--with-postgres`, and the matching modules are enabled in menuselect:
  `res_odbc`, `res_odbc_transaction`, `res_config_odbc`, `func_odbc`,
  `cdr_odbc`, `cdr_adaptive_odbc`, `cdr_pgsql` and `res_config_pgsql`. Without
  those headers `./configure` skipped all of them silently, which ruled out
  realtime over ODBC (`extconfig.conf`) and CDR straight to PostgreSQL.
- Runtime ships `unixODBC` (driver manager, and `isql` to debug a DSN) and
  `libpq`, linked by `cdr_pgsql`/`res_config_pgsql` and by the driver.
- **psqlodbc built from source** (`PSQLODBC_VERSION`, default
  `REL-17_00_0010`) and copied into the runtime as `/usr/lib64/psqlodbcw.so`.
  The `postgresql-odbc` RPM only exists in the full RHEL AppStream, which UBI
  does not carry; building it keeps the image free of EPEL and of subscription
  entitlements — the same reasoning already applied to libsrtp.
- The smoke test asserts `res_odbc` is loaded, so a dependency regression fails
  the build instead of shipping quietly.

### Notes
- Module enables are tolerant: one missing from a given Asterisk version is
  skipped with a message instead of aborting the build.
- No DSN is baked into the image. Provide `/etc/odbc.ini`, `/etc/odbcinst.ini`
  and `res_odbc.conf` at runtime (volume or bind mount).

### Image matrix
| Image tag | Asterisk | SIP driver |
| --- | --- | --- |
| `lucasvirgilioo/asterisk-ubi9:22.10.1` | 22.10.1 | chan_pjsip |
| `lucasvirgilioo/asterisk-ubi9:20.20.1-chan_sip` | 20.20.1 | chan_sip (legacy) |

## [1.1.1] - 2026-07-28

CI, tooling and docs only — image contents are functionally unchanged from 1.1.0.

### Added
- Automated **GitHub Release** on `v*` tags: after both variants build, test and
  push, a release is created with notes from the matching CHANGELOG section
  (`softprops/action-gh-release@v3`).
- `docs/dockerhub-overview.md` — Docker Hub overview with a dynamic `IMAGE`
  variable and build-it-yourself instructions.

### Changed
- Bumped `actions/checkout@v4` → `@v7` (drops the deprecated Node 20 runtime).

### Fixed
- Smoke test raced on CI runners: the post-boot checks now retry for a settle
  window and dump container state/logs on failure (`core waitfullybooted` can
  return before `chan_pjsip`/transport initialization finishes).

### Image matrix
| Image tag | Asterisk | SIP driver |
| --- | --- | --- |
| `lucasvirgilioo/asterisk-ubi9:22.10.1` | 22.10.1 | chan_pjsip |
| `lucasvirgilioo/asterisk-ubi9:20.20.1-chan_sip` | 20.20.1 | chan_sip (legacy) |

## [1.1.0] - 2026-07-27

### Added
- Legacy **Asterisk 20.20.1** variant with the `chan_sip` channel driver
  (`SIP_DRIVER=chan_sip`), pinned to 20.x since `chan_sip` was removed in
  Asterisk 21. Image tag `asterisk:20.20.1-chan_sip`.
- Parameterized `Containerfile` via build-args (`AST_VERSION`, `SIP_DRIVER`,
  `CODEC_AST_TAG`, `CODEC_VARIANT`) — a single image definition builds every
  supported version/driver combination.
- Per-variant configuration trees: `config/pjsip/` and `config/chan_sip/`.
- `Makefile` with build/test/up/down targets per variant.
- GitHub Actions CI (`.github/workflows/ci.yml`): builds both variants and runs
  a boot smoke test (fully-booted + expected SIP driver + transports).
- `LICENSE` (MIT), `CHANGELOG.md`, `VERSION`.

### Changed
- `g729`/`g723` codec tag is now a build-arg (`CODEC_AST_TAG`): `ast220` for
  Asterisk 22, `ast200` for Asterisk 20.
- Split `docker-compose.yml` (pjsip/22, default) and
  `docker-compose.chan_sip.yml` (chan_sip/20).

### Image matrix
| Image tag | Asterisk | SIP driver |
| --- | --- | --- |
| `lucasvirgilioo/asterisk-ubi9:22.10.1` | 22.10.1 | chan_pjsip |
| `lucasvirgilioo/asterisk-ubi9:20.20.1-chan_sip` | 20.20.1 | chan_sip (legacy) |

## [1.0.0] - 2026-07-17

### Added
- Initial **Asterisk 22.10.1** image on `redhat/ubi9-minimal`, built from
  source, multi-stage, non-root (uid 1000), tini as PID1.
- `chan_pjsip` stack with SRTP, AMI (5038), RTP (10000-20000/udp) and
  self-signed TLS (5061) tooling.
- `libsrtp` built from source (shared library) to satisfy Asterisk's SRTP
  configure check.
- Healthcheck via `core waitfullybooted`; graceful shutdown via
  `core stop gracefully` on SIGTERM.
- `g729`/`g723` (ast220) + `codec_opus` binary codecs.

[1.1.1]: https://github.com/lucasvirgilioo/asterisk-ubi9/releases/tag/v1.1.1
[1.1.0]: https://github.com/lucasvirgilioo/asterisk-ubi9/releases/tag/v1.1.0
[1.0.0]: https://github.com/lucasvirgilioo/asterisk-ubi9/releases/tag/v1.0.0
