# asterisk-ubi9

Minimal, **non-root** [Asterisk](https://www.asterisk.org/) PBX built **from
source** on Red Hat **UBI9-minimal**. Multi-stage, small runtime image, with a
real healthcheck and graceful shutdown. A single parameterized build produces a
modern **chan_pjsip** image (Asterisk 22) and a legacy **chan_sip** image
(Asterisk 20).

> **Open source — build it yourself or pull a prebuilt image.**
> Source & `Containerfile`: **https://github.com/lucasvirgilioo/asterisk-ubi9**
> Building/forking? Set `IMAGE` in the commands below to your own name
> (e.g. `IMAGE=youruser/asterisk-ubi9`) — pulling this image is optional.

## Tags

| Tag | Asterisk | SIP driver |
| --- | --- | --- |
| `22.12.0`, `22`, `latest` | 22.12.0 | `chan_pjsip` |
| `20.22.0-chan_sip`, `20-chan_sip` | 20.22.0 | `chan_sip` (legacy — removed in Asterisk 21) |

Both variants include: SRTP (libsrtp from source), `codec_opus` + `g729`/`g723`
codecs, AMI (5038), RTP 10000-20000/udp, and self-signed TLS tooling (5061).
Non-root (uid 1000), `tini` as PID1.

## Quick start

```bash
# Published image, or point IMAGE at your own build/fork:
IMAGE=lucasvirgilioo/asterisk-ubi9

podman run -d --name asterisk --network host \
  --cap-drop ALL --stop-timeout 300 \
  "$IMAGE:22.12.0"                 # or "$IMAGE:20.22.0-chan_sip"
```

Docker users: replace `podman` with `docker`. `--network host` is recommended
for VoIP (RTP straight on the host, no per-port proxy).

## Build it yourself (no pull required)

Fully reproducible from source — pulling the image is optional:

```bash
git clone https://github.com/lucasvirgilioo/asterisk-ubi9.git
cd asterisk-ubi9

# Build under your own name if you like:
IMAGE=youruser/asterisk-ubi9

make build          IMAGE=$IMAGE   # both variants
make build-pjsip    IMAGE=$IMAGE   # Asterisk 22 (chan_pjsip)
make build-chan-sip IMAGE=$IMAGE   # Asterisk 20 (chan_sip, legacy)
```

Build-args (for a raw `podman build`): `AST_VERSION`, `SIP_DRIVER`
(`pjsip`|`chan_sip`), `CODEC_AST_TAG` (`ast220` for 22, `ast200` for 20),
`CODEC_VARIANT` (default `x86_64-core2-sse4`).

## Ports

| Port | Proto | Use |
| --- | --- | --- |
| 5060 | udp/tcp | SIP |
| 5061 | tcp | SIP TLS |
| 5038 | tcp | AMI (manager) |
| 10000-20000 | udp | RTP (media) |

## Configuration & TLS

Config lives in `/etc/asterisk`. Mount your own to override the baked defaults:

```bash
podman run -d --name asterisk --network host --userns=keep-id \
  -v ./config/pjsip:/etc/asterisk:Z \
  "$IMAGE:22.12.0"
```

TLS (5061) is enabled and expects a cert at
`/etc/asterisk/keys/asterisk.{crt,key}` (a `generate-selfsigned-cert.sh` helper
is included). On **rootless Podman**, add `--userns=keep-id` so the mounted key
(owned by your host user) is readable by the container's `asterisk` user.

## ODBC & PostgreSQL

`res_odbc`, `res_config_odbc`, `func_odbc`, `cdr_odbc`, `cdr_adaptive_odbc`,
`cdr_pgsql` and `res_config_pgsql` are built in, and the runtime carries
`unixODBC` plus `psqlodbcw.so`. No DSN is baked in — mount `/etc/odbc.ini`,
`/etc/odbcinst.ini` and your `res_odbc.conf`, then check it with
`asterisk -rx "odbc show all"`. That covers realtime configuration
(`extconfig.conf`) and CDR written straight to a database.

## Health & shutdown

- **Healthcheck:** `asterisk -rx "core waitfullybooted"`.
- **Graceful shutdown:** `core stop gracefully` on SIGTERM (drains active calls;
  pair with a generous `--stop-timeout` / `stop_grace_period`).

## License

MIT (this packaging). Asterisk is GPLv2; the `g729`/`g723` and `codec_opus`
binaries carry their own licenses — review them for your use case.
