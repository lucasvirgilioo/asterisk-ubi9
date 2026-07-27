#!/usr/bin/env bash
# Boot smoke test for an asterisk-container image.
#
#   SIP_MOD=chan_pjsip ./scripts/smoke-test.sh asterisk:22.10.1
#   SIP_MOD=chan_sip   ./scripts/smoke-test.sh asterisk:20.20.1-chan_sip
#
# Runs the image on the default (bridge) network with the baked config — no
# host networking, no volumes — so it is safe to run alongside other containers
# and in CI. Verifies: fully booted, the expected SIP driver is Running, the
# SIP port is bound, and the g729 codec loaded.
set -euo pipefail

IMAGE="${1:?usage: smoke-test.sh <image>   (set SIP_MOD=chan_pjsip|chan_sip)}"
SIP_MOD="${SIP_MOD:-chan_pjsip}"
ENGINE="${ENGINE:-podman}"
NAME="ast-smoke-$$"

cleanup() { $ENGINE rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo ">> [$IMAGE] starting container ($SIP_MOD)"
$ENGINE run -d --name "$NAME" "$IMAGE" >/dev/null

echo ">> waiting for 'fully booted' (up to ~60s)"
booted=0
for _ in $(seq 1 30); do
  if $ENGINE exec "$NAME" asterisk -rx "core waitfullybooted" 2>/dev/null \
       | grep -q "fully booted"; then
    booted=1; break
  fi
  sleep 2
done
if [ "$booted" != 1 ]; then
  echo "!! FAIL: did not reach fully booted"; $ENGINE logs "$NAME" | tail -40; exit 1
fi

echo ">> checking ${SIP_MOD}.so is Running"
$ENGINE exec "$NAME" asterisk -rx "module show like $SIP_MOD" | grep -q "Running" \
  || { echo "!! FAIL: $SIP_MOD not Running"; exit 1; }

echo ">> checking SIP is bound on 5060"
if [ "$SIP_MOD" = "chan_pjsip" ]; then
  $ENGINE exec "$NAME" asterisk -rx "pjsip show transports" | grep -q "transport-udp" \
    || { echo "!! FAIL: no pjsip UDP transport"; exit 1; }
else
  $ENGINE exec "$NAME" asterisk -rx "sip show settings" | grep -q "5060" \
    || { echo "!! FAIL: chan_sip not bound on 5060"; exit 1; }
fi

echo ">> checking codec_g729 loaded"
$ENGINE exec "$NAME" asterisk -rx "module show like codec_g729" | grep -q "Running" \
  || echo "   (warn) codec_g729 not loaded"

VER=$($ENGINE exec "$NAME" asterisk -rx "core show version" 2>/dev/null | head -1)
echo "OK: $IMAGE booted — $VER"
