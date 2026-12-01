#!/bin/sh
# bootstrap.sh: fetch the packages mbuild.lock pins into .mbuild/deps, then build a throwaway mbuild0 with plain mettle

set -eu
cd "$(dirname "$0")/.."
METTLE="${METTLE:-mettle}"
reg="${MBUILD_REGISTRY:-https://the-mettle-project.github.io/Mettle/registry}"
mkdir -p .mbuild/deps
grep -v '^#' mbuild.lock | while read -r name ver from sum; do
  d=".mbuild/deps/$name"
  [ -d "$d" ] && continue
  t="$d.tar"
  echo "fetching $name $ver"
  curl -fsSL --proto =https "$reg/v1/archives/$name-${ver#v}.tar" -o "$t"
  got=$(sha256sum "$t" | cut -d' ' -f1)
  if [ "sha256:$got" != "$sum" ]; then rm -f "$t"; echo "bootstrap: $name $ver: sha256 $got, mbuild.lock says $sum" >&2; exit 1; fi
  mkdir -p "$d"
  tar -xf "$t" -C "$d" --no-same-owner --no-same-permissions
  rm -f "$t"
done
if [ ! -f mettle.deps ]; then
  {
    echo "# >>> mbuild: generated, edits inside this block are overwritten"
    grep -v '^#' mbuild.lock | while read -r name rest; do echo "$name=./.mbuild/deps/$name"; done
    echo "# <<< mbuild"
  } > mettle.deps
fi
"$METTLE" --build src/main.mettle -o mbuild0
