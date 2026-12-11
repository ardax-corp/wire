#!/usr/bin/env bash
# Build wire with the newest published spool and coil of CHANNEL: download
# spool-TRIPLE from spool's CHANNEL release (checked against its
# SHA256SUMS), let it install coil from coil-lang's CHANNEL release
# (`spool setup --coil-only`), then `spool install --locked` and
# `spool build` this checkout into OUT.
#
#   scripts/self_build.sh TRIPLE OUT [CHANNEL]
#
# CHANNEL is `edge` (the rolling snapshot of main), `stable` (the newest
# tagged release) or a release tag. Prints the path of the spool it used on
# the last line of stderr as `spool: PATH`, so callers can run tests with it.
set -euo pipefail

triple="$1"
out="$2"
channel="${3:-edge}"
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$channel" == "stable" ]]; then
  base="${SPOOL_RELEASE_URL:-https://github.com/ardax-corp/spool/releases/latest/download}"
else
  base="${SPOOL_RELEASE_URL:-https://github.com/ardax-corp/spool/releases/download/$channel}"
fi
exe=""
case "$triple" in *-windows-*) exe=".exe" ;; esac

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

work="$root/.bootstrap/self-build"
rm -rf "$work"
mkdir -p "$work"
spool="$work/spool$exe"
asset="spool-$triple$exe"
curl -fsSL --retry 3 --proto '=https' -o "$work/SHA256SUMS" "$base/SHA256SUMS"
want="$(tr -d '\r' < "$work/SHA256SUMS" | awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }')"
if [[ -z "$want" ]]; then
  echo "self_build: the $channel spool release has no $asset" >&2
  exit 1
fi
curl -fsSL --retry 3 --proto '=https' -o "$spool" "$base/$asset"
have="$(sha256_of "$spool")"
if [[ "$want" != "$have" ]]; then
  echo "self_build: checksum mismatch for $asset (want $want, got $have)" >&2
  exit 1
fi
chmod +x "$spool"
echo "self_build: spool $channel for $triple: $("$spool" --version)" >&2

# coil from the same channel, into $COIL_HOME/bin (spool looks there).
"$spool" setup --channel "$channel" --coil-only >&2

mkdir -p "$(dirname "$out")"
(cd "$root" && "$spool" install --locked >&2 && "$spool" build -o "$out" >&2)
"$out" --version >&2
echo "spool: $spool" >&2
