#!/usr/bin/env bash
# Build babelfish-sw:dev. Serialised under the shared heavy-job lock.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)" || exit 1
ext="$(cd "$here/.." && pwd)" || exit 1
engine="${ENGINE_DIR:-$ext/../postgresql_modified_for_babelfish}"
avail=$(free -g | awk '/^Mem:/{print $7}')
[ "$avail" -ge 3 ] || { echo "only ${avail} GB available, need >= 3 (never go below 2)"; exit 1; }
# Export the engine tree without .git so the build context stays small.
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$engine" archive HEAD | tar -x -C "$tmp"
cd "$ext"
DOCKER_BUILDKIT=1 flock /tmp/heavy-job.lock \
  docker build --build-context engine="$tmp" -f solarwinds/Dockerfile -t babelfish-sw:dev "$@" .
