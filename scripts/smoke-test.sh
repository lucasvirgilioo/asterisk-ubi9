#!/usr/bin/env bash
# Boot smoke test for an asterisk-container image.
#
#   SIP_MOD=chan_pjsip ./scripts/smoke-test.sh asterisk:22.12.0
#   SIP_MOD=chan_sip   ./scripts/smoke-test.sh asterisk:20.22.0-chan_sip
#
# Runs the image on the default (bridge) network with the baked config — no
# host networking, no volumes — so it is safe to run alongside other containers
# and in CI. Verifies: fully booted, the expected SIP driver is Running, the
# SIP port is bound, the g729 codec loaded and res_odbc is present.
#
# Checks are retried for a settle window: on slower/faster CI runners the
# "fully booted" flag can be set while chan_pjsip/transport init is still
# finishing, so a single-shot check races. On failure the container state and
# logs are dumped for diagnosis.
set -euo pipefail

IMAGE="${1:?usage: smoke-test.sh <image>   (set SIP_MOD=chan_pjsip|chan_sip)}"
SIP_MOD="${SIP_MOD:-chan_pjsip}"
ENGINE="${ENGINE:-podman}"
SETTLE="${SETTLE:-40}"          # seconds to keep retrying the post-boot checks
NAME="ast-smoke-$$"

cleanup() { $ENGINE rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

cli() { $ENGINE exec "$NAME" asterisk -rx "$1" 2>/dev/null; }

dump_diag() {
  echo "---- DIAGNOSTICS ----"
  cli "core show version" || true
  echo "-- SIP driver / pjsip modules --"
  cli "module show like ${SIP_MOD#chan_}" || true
  echo "-- modules not running --"
  $ENGINE exec "$NAME" asterisk -rx "module show" 2>/dev/null \
    | grep -iE "not running|declined|fail" || echo "(none)"
  echo "-- container logs (tail) --"
  $ENGINE logs --tail 60 "$NAME" 2>&1 || true
  echo "---------------------"
}

# retry <label> <fn> : run fn until it succeeds or SETTLE elapses
retry() {
  local label="$1" fn="$2" deadline=$(( SECONDS + SETTLE ))
  until "$fn"; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "!! FAIL: $label"; dump_diag; exit 1
    fi
    sleep 2
  done
}

mod_running() { cli "module show like $SIP_MOD" | grep -q "Running"; }
res_odbc_loaded() { cli "module show like res_odbc" | grep -q "res_odbc.so"; }
sip_bound() {
  if [ "$SIP_MOD" = "chan_pjsip" ]; then
    cli "pjsip show transports" | grep -q "transport-udp"
  else
    cli "sip show settings" | grep -q "5060"
  fi
}

echo ">> [$IMAGE] starting container ($SIP_MOD)"
$ENGINE run -d --name "$NAME" "$IMAGE" >/dev/null

echo ">> waiting for 'fully booted' (up to ~60s)"
booted=0
for _ in $(seq 1 30); do
  if cli "core waitfullybooted" | grep -q "fully booted"; then booted=1; break; fi
  sleep 2
done
if [ "$booted" != 1 ]; then
  echo "!! FAIL: did not reach fully booted"; dump_diag; exit 1
fi

echo ">> checking ${SIP_MOD}.so is Running"
retry "${SIP_MOD} not Running" mod_running

echo ">> checking SIP is bound on 5060"
retry "SIP not bound on 5060" sip_bound

echo ">> checking codec_g729 loaded"
# Retried like the other checks (a single shot raced the module loader), but
# still only a warning: the codec is an external binary, not built here.
g729_deadline=$(( SECONDS + SETTLE ))
until cli "module show like codec_g729" | grep -q "Running"; do
  if [ "$SECONDS" -ge "$g729_deadline" ]; then
    echo "   (warn) codec_g729 not loaded"; break
  fi
  sleep 2
done

# res_odbc only exists when the build stage found unixODBC headers. It loads
# with no DSN configured, so this is a pure "was it built?" guard.
echo ">> checking res_odbc loaded"
retry "res_odbc not loaded (unixODBC-devel missing at build time?)" res_odbc_loaded

echo "OK: $IMAGE booted — $(cli 'core show version' | head -1)"
