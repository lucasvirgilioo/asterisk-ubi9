# asterisk-ubi9

[![CI](https://github.com/lucasvirgilioo/asterisk-ubi9/actions/workflows/ci.yml/badge.svg)](https://github.com/lucasvirgilioo/asterisk-ubi9/actions/workflows/ci.yml)
[![Docker Hub](https://img.shields.io/docker/pulls/lucasvirgilioo/asterisk-ubi9)](https://hub.docker.com/r/lucasvirgilioo/asterisk-ubi9)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Production-minded [Asterisk](https://www.asterisk.org/) container built **from
source** on `redhat/ubi9-minimal`. Multi-stage, non-root, small runtime image,
with a real healthcheck and graceful shutdown. A single parameterized
`Containerfile` builds every supported Asterisk version / SIP driver.

Podman-first (works with Docker too).

## Image matrix

| Image tag | Asterisk | SIP driver | Notes |
| --- | --- | --- | --- |
| `lucasvirgilioo/asterisk-ubi9:22.12.0` (`:22`, `:latest`) | 22.12.0 | `chan_pjsip` | Default / recommended |
| `lucasvirgilioo/asterisk-ubi9:20.22.0-chan_sip` (`:20-chan_sip`) | 20.22.0 | `chan_sip` | Legacy — `chan_sip` was removed in Asterisk 21 |

```bash
podman pull docker.io/lucasvirgilioo/asterisk-ubi9:22.12.0              # pjsip / Asterisk 22
podman pull docker.io/lucasvirgilioo/asterisk-ubi9:20.22.0-chan_sip     # chan_sip / Asterisk 20
```

Both images share: SRTP (libsrtp from source), `codec_opus` + `g729`/`g723`
binary codecs, AMI on 5038, RTP 10000-20000/udp, and self-signed TLS tooling on
5061. Non-root (uid 1000), `tini` as PID1.

## Features

- **From source** on UBI9-minimal (`microdnf`, CRB enabled, no EPEL).
- **Bundled** pjproject + jansson (`--with-pjproject-bundled --with-jansson-bundled`).
- **libsrtp** built from source as a shared library (satisfies Asterisk's SRTP
  configure check; the static lib alone fails against `libcrypto`).
- **ODBC + PostgreSQL**: `res_odbc`, `res_config_odbc`, `func_odbc`,
  `cdr_odbc`, `cdr_adaptive_odbc`, `cdr_pgsql` and `res_config_pgsql` built in,
  with `unixODBC` and `psqlodbcw.so` at runtime — enough for realtime
  configuration and CDR in a database (see [ODBC](#odbc)).
- **Non-root**, all ports > 1024 (no `CAP_NET_BIND_SERVICE`).
- **Healthcheck** via `core waitfullybooted`; **graceful shutdown** via
  `core stop gracefully` on SIGTERM (trapped in the entrypoint under tini).
- **`/usr/lib64/asterisk` is not a volume** — modules are an immutable image
  artifact (avoids masking / stale modules on upgrade).

## Repository layout

```
.
├── Containerfile                 # parameterized multi-stage build
├── entrypoint.sh                 # tini PID1: trap SIGTERM -> core stop gracefully
├── Makefile                      # build/test/up/down helpers
├── docker-compose.yml            # default: pjsip / Asterisk 22
├── docker-compose.chan_sip.yml   # legacy: chan_sip / Asterisk 20
├── scripts/smoke-test.sh         # boot smoke test (used by Make + CI)
├── .github/workflows/ci.yml      # build both variants + smoke test
├── config/
│   ├── pjsip/                     # /etc/asterisk for the pjsip variant
│   └── chan_sip/                  # /etc/asterisk for the chan_sip variant
├── LICENSE  CHANGELOG.md  VERSION
```

## Build

> `--format docker` is required so **Podman** preserves the `HEALTHCHECK`
> instruction (OCI format drops it). The Makefile already passes it.

```bash
make build            # both variants
make build-pjsip      # lucasvirgilioo/asterisk-ubi9:22.12.0
make build-chan-sip   # lucasvirgilioo/asterisk-ubi9:20.22.0-chan_sip
```

Or directly:

```bash
podman build --format docker \
  --build-arg AST_VERSION=20.22.0 \
  --build-arg SIP_DRIVER=chan_sip \
  --build-arg CODEC_AST_TAG=ast200 \
  -t docker.io/lucasvirgilioo/asterisk-ubi9:20.22.0-chan_sip .
```

Build-args: `AST_VERSION`, `SIP_DRIVER` (`pjsip`|`chan_sip`), `CODEC_AST_TAG`
(`ast220` for 22, `ast200` for 20), `CODEC_VARIANT` (default
`x86_64-core2-sse4`; use `x86_64-core2` if the target CPU lacks SSE4.1).

> The build needs **network access** (`codec_opus`, g729/g723 and the Asterisk
> source are fetched during the build).

## Run

Default (pjsip / Asterisk 22):

```bash
make up                 # podman-compose up -d
# or
podman-compose up -d
```

Legacy (chan_sip / Asterisk 20):

```bash
make up-chan-sip
# or
podman-compose -f docker-compose.chan_sip.yml up -d
```

> The two variants both bind 5060/5061/5038 on the host (`network_mode: host`),
> so run **one at a time** on a given host.

## Test

```bash
make test-pjsip        # boot + chan_pjsip + transports
make test-chan-sip     # boot + chan_sip + 5060 bound
```

## Ports

| Port | Proto | Use |
| --- | --- | --- |
| 5060 | udp/tcp | SIP |
| 5061 | tcp/udp | SIP TLS |
| 5038 | tcp | AMI (manager) |
| 10022 | tcp | Custom |
| 10000-20000 | udp | RTP (media) |

## TLS (5061)

Both variants ship the TLS transport **enabled**, pointing at
`/etc/asterisk/keys/asterisk.{crt,key}`. Generate a self-signed cert (dev/test):

```bash
make cert-pjsip          # or: make cert-chan-sip
# -> config/<variant>/keys/asterisk.{crt,key}
```

**Rootless Podman note:** bind-mounted files owned by your host user appear as
`root:root` inside the container, so the `asterisk` user (uid 1000) cannot read
the key and TLS fails to load. The compose files set `userns_mode: keep-id` to
map your host uid to `asterisk`. For a bare `podman run`, add `--userns=keep-id`.

Verify:

```bash
podman exec asterisk asterisk -rx "pjsip show transports"   # pjsip: udp/tcp/tls
podman exec asterisk-chan-sip asterisk -rx "sip show settings" | grep -i tls
echo | openssl s_client -connect <host>:5061                # TLSv1.2 handshake
```

For production, replace `asterisk.{crt,key}` with a cert from a trusted CA
(same filenames) and reload: `asterisk -rx "pjsip reload"` (or `sip reload`).

## Configuration

Config lives in `config/<variant>/` and is mounted read-write over
`/etc/asterisk` (see compose). Edit and reload without restarting:

```bash
podman exec asterisk asterisk -rx "pjsip reload"     # pjsip
podman exec asterisk-chan-sip asterisk -rx "sip reload"   # chan_sip
```

Change these before production: AMI secret (`manager.conf`), the example
extension password (`pjsip.conf` / `sip.conf`), and the AMI ACL.

## ODBC

The ODBC stack is compiled in, but **no DSN is baked into the image** — mount
your own. A minimal PostgreSQL setup:

```ini
# odbcinst.ini
[PostgreSQL]
Driver = /usr/lib64/psqlodbcw.so

# odbc.ini — no credentials here; they belong in res_odbc.conf
[asterisk]
Driver     = PostgreSQL
Servername = db
Port       = 5432
Database   = asterisk
```

```ini
; res_odbc.conf
[asterisk]
enabled  => yes
dsn      => asterisk
username => asterisk
password => secret
pre-connect => yes
```

```bash
podman run -d --name asterisk \
  -v ./odbc.ini:/etc/odbc.ini:ro \
  -v ./odbcinst.ini:/etc/odbcinst.ini:ro \
  -v ./config/chan_sip:/etc/asterisk \
  lucasvirgilioo/asterisk-ubi9:20.22.0-chan_sip

podman exec asterisk asterisk -rx "odbc show all"   # connection status
podman exec asterisk isql -v asterisk user pass     # query the DSN directly
```

With a connection up, `extconfig.conf` maps configuration families to database
tables (realtime) and `cdr_pgsql.conf` writes CDR straight to PostgreSQL.

## Versioning

Project SemVer is tracked in `VERSION` and `CHANGELOG.md`, independent of the
Asterisk version each image ships. Tagging `v*` triggers CI to build, test and
(optionally) push images to GHCR.

## License

MIT (this packaging). Asterisk is GPLv2; the g729/g723 and `codec_opus`
binaries carry their own licenses — review them for your use case. See
[`LICENSE`](LICENSE).
