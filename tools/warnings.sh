#!/bin/sh
# counts the compiler warnings in LOG, skipping those in packages under .mbuild/deps
awk '/^-- .*:[0-9]+:[0-9]+ -+$/ { dep = index($0, "/.mbuild/deps/") > 0 } /^warning/ { if (!dep) n++; dep = 0 } END { print n + 0 }' "$@"
