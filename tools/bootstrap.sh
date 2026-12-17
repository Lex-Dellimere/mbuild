#!/bin/sh
# install the packages mettle.lock pins through mettle pkg, then build a throwaway mbuild0 with plain mettle

set -eu
cd "$(dirname "$0")/.."
METTLE="${METTLE:-mettle}"
if [ ! -f mettle.deps ]; then
  {
    echo "# >>> mbuild: generated, edits inside this block are overwritten"
    echo "tui=./lib/tui/src"
    echo "mbuild=."
    echo "# <<< mbuild"
  } > mettle.deps
fi
"$METTLE" pkg install --frozen
"$METTLE" --build src/main.mettle -o mbuild0
