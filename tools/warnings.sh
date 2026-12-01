#!/bin/sh
# warnings.sh [LOG]: how many compiler warnings in LOG are in mbuild's own files, not in a package under .mbuild/deps
awk '/^-- .*:[0-9]+:[0-9]+ -+$/ { dep = index($0, "/.mbuild/deps/") > 0 } /^warning/ { if (!dep) n++; dep = 0 } END { print n + 0 }' "$@"
