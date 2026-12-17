#!/bin/sh
# make-mettle-registry.sh ROOT: a registry in the compiler's format at ROOT/mreg, packed by
# `mettle pkg pack`, the package sources in ROOT/msrc.
# textkit 1.0.0 and 1.1.0 (doc comments on some functions, a README), greet 1.0.0 (requires
# textkit 1.0.0, no README), badsha 1.0.0 (its release line names another sha256),
# old 1.0.0 (yanked).
set -eu
METTLE="${METTLE:-mettle}"
ROOT=$(mkdir -p "$1" && cd "$1" && pwd); REG="$ROOT/mreg"; SRC="$ROOT/msrc"
rm -rf "$REG" "$SRC"; mkdir -p "$REG/v1/packages" "$REG/v1/archives" "$SRC"
# mk NAME VERSION [REQUIRE-LINES]: mettle.package, LICENSE and README in $SRC/NAME-VERSION
mk() {
  d="$SRC/$1-$2"; mkdir -p "$d"
  printf 'name = %s\nversion = %s\n' "$1" "$2" > "$d/mettle.package"
  printf 'description = %s test package\nlicense = MIT\n' "$1" >> "$d/mettle.package"
  printf 'source = https://example.com/%s\n%s' "$1" "${3:-}" >> "$d/mettle.package"
  echo MIT > "$d/LICENSE"
  printf '# %s\n' "$1" > "$d/README.md"
}
# pkg NAME VERSION [yanked]: packs $SRC/NAME-VERSION and adds its release line
pkg() {
  d="$SRC/$1-$2"
  out=$("$METTLE" pkg pack "$d" -o "$REG/v1/archives/$1-$2.tar")
  sha=$(printf '%s\n' "$out" | sed -n 's/^sha256 //p')
  size=$(printf '%s\n' "$out" | sed -n 's/^size //p')
  needs=$(sed -n 's/^require = \([^ ]*\) \(.*\)$/\1@\2/p' "$d/mettle.package" | paste -sd, -)
  [ -n "$needs" ] || needs=-
  f="$REG/v1/packages/$1.txt"
  [ -f "$f" ] ||
    printf 'mettle-registry-1\nname\t%s\ndescription\t%s test package\n' "$1" "$1" > "$f"
  printf 'release\t%s\t%s\t%s\t-\t%s\t%s\n' "$2" "$sha" "$size" "${3:-live}" "$needs" >> "$f"
}

for v in 1.0.0 1.1.0; do
  mk textkit $v
  cat > "$SRC/textkit-$v/textkit.mettle" <<EOF
// Appends a bang to s.
// Keeps the case.
export fn tk_shout(s: string) -> string {
  return s + "!";
}

/// The version of this textkit.
export fn tk_version() -> string {
  return "textkit $v";
}
EOF
  cat > "$SRC/textkit-$v/extra.mettle" <<'EOF'
// A comment a blank line away is no doc.

export fn tk_twice(s: string) -> string {
  return s + s;
}
EOF
done
cat > "$SRC/textkit-1.1.0/README.md" <<'EOF'
# textkit

Small text helpers: shout, twice.
No allocation.

## Use

import "textkit/textkit";
EOF
pkg textkit 1.0.0
pkg textkit 1.1.0

mk greet 1.0.0 'require = textkit 1.0.0
'
rm "$SRC/greet-1.0.0/README.md"
cat > "$SRC/greet-1.0.0/greet.mettle" <<'EOF'
import "textkit/textkit";

export fn gr_hello(name: string) -> string {
  var s: string = "hello " + name;
  return tk_shout(s);
}
EOF
pkg greet 1.0.0

mk badsha 1.0.0
printf 'export fn bs_x() -> int32 {\n  return 1;\n}\n' > "$SRC/badsha-1.0.0/badsha.mettle"
pkg badsha 1.0.0
zero=0000000000000000000000000000000000000000000000000000000000000000
sed -i "s/^\(release\t1\.0\.0\t\)[0-9a-f]*/\1$zero/" "$REG/v1/packages/badsha.txt"

mk old 1.0.0
printf 'export fn old_x() -> int32 {\n  return 1;\n}\n' > "$SRC/old-1.0.0/old.mettle"
pkg old 1.0.0 yanked

{
  echo mettle-registry-1
  for n in badsha greet old textkit; do
    f="$REG/v1/packages/$n.txt"
    v=$(awk -F'\t' '$1 == "release" && $6 == "live" {print $2}' "$f" | sort -V | tail -1)
    [ -n "$v" ] || v=$(awk -F'\t' '$1 == "release" {print $2}' "$f" | sort -V | tail -1)
    printf 'package\t%s\t%s\t%s test package\n' "$n" "$v" "$n"
  done
} > "$REG/v1/index.txt"
