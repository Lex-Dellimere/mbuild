#!/bin/sh
# make-registry.sh ROOT: a registry in the compiler's format at ROOT/registry, packed by
# `mettle pkg pack`, the package sources in ROOT/src and the app project in ROOT/app.
set -eu
METTLE="${METTLE:-mettle}"
ROOT=$(mkdir -p "$1" && cd "$1" && pwd); REG="$ROOT/registry"; SRC="$ROOT/src"
rm -rf "$REG" "$SRC"; mkdir -p "$REG/v1/packages" "$REG/v1/archives" "$SRC"
# mk NAME VERSION: mettle.package and LICENSE in $SRC/NAME-VERSION; $REQ holds NAME@VERSION
# requirements, $DESC the description, $COMPILER the oldest compiler. lines for fn project()
# of an mbuild.mettle come on stdin; with none the package has no mbuild.mettle.
mk() {
  d="$SRC/$1-$2"; mkdir -p "$d"
  {
    printf 'name = %s\nversion = %s\ndescription = %s\nlicense = MIT\n' "$1" "${2#v}" "${DESC:-$1 test package}"
    [ -z "${COMPILER:-}" ] || printf 'compiler = %s\n' "$COMPILER"
    for r in ${REQ:-}; do printf 'require = %s %s\n' "${r%@*}" "${r#*@}"; done
  } > "$d/mettle.package"
  echo MIT > "$d/LICENSE"
  body=$(cat)
  [ -z "$body" ] || printf 'import "mbuild/api";\n\nfn project() {\n  mb_package("%s", "%s");\n%s\n}\n' "$1" "$2" "$body" > "$d/mbuild.mettle"
}
# pkg NAME VERSION [yanked]: packs $SRC/NAME-VERSION and adds its release line
pkg() {
  d="$SRC/$1-$2"; v="${2#v}"
  out=$("$METTLE" pkg pack "$d" -o "$REG/v1/archives/$1-$v.tar")
  sha=$(printf '%s\n' "$out" | sed -n 's/^sha256 //p'); size=$(printf '%s\n' "$out" | sed -n 's/^size //p')
  comp=$(sed -n 's/^compiler = //p' "$d/mettle.package"); [ -n "$comp" ] || comp=-
  needs=$(sed -n 's/^require = \([^ ]*\) \(.*\)$/\1@\2/p' "$d/mettle.package" | LC_ALL=C sort | paste -sd, -)
  [ -n "$needs" ] || needs=-
  f="$REG/v1/packages/$1.txt"
  [ -f "$f" ] || printf 'mettle-registry-1\nname\t%s\ndescription\t%s\n' "$1" "$(sed -n 's/^description = //p' "$d/mettle.package")" > "$f"
  printf 'release\t%s\t%s\t%s\t%s\t%s\t%s\n' "$v" "$sha" "$size" "$comp" "${3:-live}" "$needs" >> "$f"
}
# index.txt: each package's newest live release
index() {
  {
    echo mettle-registry-1
    for f in $(ls "$REG/v1/packages" | LC_ALL=C sort); do
      v=$(awk -F'\t' '$1 == "release" && $6 == "live" {print $2}' "$REG/v1/packages/$f" | sort -V | tail -1)
      desc=$(awk -F'\t' '$1 == "description" {print $2}' "$REG/v1/packages/$f")
      [ -z "$v" ] || printf 'package\t%s\t%s\t%s\n' "${f%.txt}" "$v" "$desc"
    done
  } > "$REG/v1/index.txt"
}

# --- strutil: v1.0.0, v1.1.0 (adds su_twice)
for v in v1.0.0 v1.1.0; do
  mk strutil $v </dev/null
  cat > "$SRC/strutil-$v/strutil.mettle" <<EOF
export fn su_shout(s: string) -> string {
  return s + "!";
}

export fn su_version() -> string {
  return "strutil $v";
}
EOF
  if [ $v != v1.0.0 ]; then
    cat >> "$SRC/strutil-$v/strutil.mettle" <<'EOF'

export fn su_twice(s: string) -> string {
  return s + s;
}
EOF
  fi
  printf 'strutil: string helpers. Every function is pure.\n' > "$SRC/strutil-$v/AGENT.rules"
  pkg strutil $v
done

# --- textfmt -> strutil v1.1.0
DESC="text formatting" REQ=strutil@1.1.0 mk textfmt v0.1.0 </dev/null
cat > "$SRC/textfmt-v0.1.0/textfmt.mettle" <<'EOF'
import "strutil/strutil";

export fn tf_banner(s: string) -> string {
  return su_twice(su_shout(s));
}
EOF
printf 'textfmt: formatting over strutil.\n' > "$SRC/textfmt-v0.1.0/AGENT.rules"
pkg textfmt v0.1.0

# --- vecmath (C + libm): v0.1.0 -> strutil v1.0.0, v0.2.0 and v0.3.0 -> v1.1.0
for v in v0.1.0 v0.2.0 v0.3.0; do
  su=v1.1.0; [ $v = v0.1.0 ] && su=v1.0.0
  REQ=strutil@${su#v} mk vecmath $v <<'EOF'
  mb_c_sources("csrc");
  mb_c_include("csrc/include");
  mb_c_flags("-O2");
  mb_on("linux");
  mb_c_libs("m");
  mb_on("");
EOF
  d="$SRC/vecmath-$v"; mkdir -p "$d/csrc/include"
  cat > "$d/csrc/include/vec.h" <<'EOF'
typedef struct { float x, y; } Vec2;
float vm_dot(Vec2 a, Vec2 b);
float vm_len(Vec2 a);
Vec2 vm_scale(Vec2 a, float k);
EOF
  cat > "$d/csrc/vec.c" <<'EOF'
#include <math.h>
#include "vec.h"
float vm_dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
float vm_len(Vec2 a) { return sqrtf(vm_dot(a, a)); }
Vec2 vm_scale(Vec2 a, float k) { Vec2 r = { a.x * k, a.y * k }; return r; }
EOF
  cat > "$d/vecmath.mettle" <<'EOF'
import "strutil/strutil";

export struct Vec2 {
  x: float32;
  y: float32;
}

export extern fn vm_dot(a: Vec2, b: Vec2) -> float32 = "vm_dot";
export extern fn vm_len(a: Vec2) -> float32 = "vm_len";
export extern fn vm_scale(a: Vec2, k: float32) -> Vec2 = "vm_scale";

export fn vm_banner() -> string {
  return su_shout("vecmath");
}

export fn vm_one() -> int32 {
  return 1;
}
EOF
  pkg vecmath $v
done

# --- apilib: v1.0.0, v1.1.0 (adds), v1.2.0 (breaks inside v1), v2.0.0
src() { mkdir -p "$SRC/$1-$2"; cat > "$SRC/$1-$2/$1.mettle"; }
for v in v1.0.0 v1.1.0 v1.2.0 v2.0.0; do mk apilib $v </dev/null; done
src apilib v1.0.0 <<'EOF'
export struct AlPair { a: int32; b: int32; }
export fn al_add(a: int32, b: int32) -> int32 { return a + b; }
export fn al_mul(a: int32, b: int32) -> int32 { return a * b; }
EOF
{ cat "$SRC/apilib-v1.0.0/apilib.mettle"; printf 'export fn al_sub(a: int32, b: int32) -> int32 { return a - b; }\n'; } | src apilib v1.1.0
src apilib v1.2.0 <<'EOF'
export struct AlPair { a: int32; b: int32; }
export fn al_add(a: int32, b: int32, c: int32) -> int32 { return a + b + c; }
export fn al_sub(a: int32, b: int32) -> int32 { return a - b; }
EOF
src apilib v2.0.0 <<'EOF'
export fn al2_add(a: int32, b: int32) -> int32 { return a + b; }
EOF
for v in v1.0.0 v1.1.0 v1.2.0 v2.0.0; do pkg apilib $v; done

# --- zero: v0 lines
for v in v0.1.0 v0.1.1 v0.2.0; do mk zero $v </dev/null; done
printf 'export fn z_one() -> int32 { return 1; }\n' | src zero v0.1.0
printf 'export fn z_one() -> int32 { return 1; }\nexport fn z_two() -> int32 { return 2; }\n' | src zero v0.1.1
printf 'export fn z_two() -> int32 { return 2; }\n' | src zero v0.2.0
for v in v0.1.0 v0.1.1 v0.2.0; do pkg zero $v; done

# --- requirers
req() { # NAME VERSION DEP DEP-VERSION; source on stdin
  REQ="$3@${4#v}" mk "$1" "$2" </dev/null
  src "$1" "$2"
  pkg "$1" "$2"
}
printf 'import "apilib/apilib";\nexport fn old_val() -> int32 { return al_add(1, 2); }\n' | req old v1.0.0 apilib v1.0.0
printf 'import "apilib/apilib";\nexport fn old_val() -> int32 { return al2_add(1, 2); }\n' | req old v1.1.0 apilib v2.0.0
printf 'import "apilib/apilib";\nexport fn new2_val() -> int32 { return al2_add(2, 2); }\n' | req new2 v1.0.0 apilib v2.0.0
printf 'import "zero/zero";\nexport fn z1_val() -> int32 { return z_one(); }\n' | req z1 v1.0.0 zero v0.1.0
printf 'import "zero/zero";\nexport fn z2_val() -> int32 { return z_two(); }\n' | req z2 v1.0.0 zero v0.2.0

# --- needs: a minimum Mettle release
echo '  mb_meta("mettle", "v0.17.0");' | COMPILER=0.17.0 mk needs v0.9.0
echo '  mb_meta("mettle", "v0.99.0");' | COMPILER=0.99.0 mk needs v1.0.0
for v in v0.9.0 v1.0.0; do
  printf 'export fn needs_val() -> int32 { return 9; }\n' | src needs $v
  pkg needs $v
done

# --- same C symbol in two packages; same exported Mettle name in two
for n in 1 2; do
  echo '  mb_c_sources("dup.c");' | mk cdup$n v1.0.0
  printf 'int dup_value(void) { return %s; }\nint cdup%s_only(void) { return dup_value(); }\n' $n $n > "$SRC/cdup$n-v1.0.0/dup.c"
  printf 'export extern fn cdup%s_only() -> int32 = "cdup%s_only";\n' $n $n | src cdup$n v1.0.0
  pkg cdup$n v1.0.0
  mk clash$n v1.0.0 </dev/null
  printf 'export fn clash_name() -> int32 { return %s; }\n' $n | src clash$n v1.0.0
  pkg clash$n v1.0.0
done

# --- yanky: v1.0.0, v1.0.1 yanked
for v in v1.0.0 v1.0.1; do
  mk yanky $v </dev/null
  printf 'export fn yk_version() -> string {\n  return "yanky %s";\n}\n' $v > "$SRC/yanky-$v/yanky.mettle"
done
pkg yanky v1.0.0
pkg yanky v1.0.1 yanked

# --- badsum: its release line names another sha256
mk badsum v1.0.0 </dev/null
printf 'export fn bs() -> int32 {\n  return 1;\n}\n' > "$SRC/badsum-v1.0.0/badsum.mettle"
pkg badsum v1.0.0
sed -i 's/^\(release\t1\.0\.0\t\)[0-9a-f]*/\19f8e7d6c5b4a39210f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a6978/' "$REG/v1/packages/badsum.txt"

# --- webfw: init.rules (options db, port), two templates, AGENT.rules; sqlite
mk sqlite v1.2.0 </dev/null
printf 'export fn sqlite_open() -> int32 {\n  return 0;\n}\n' > "$SRC/sqlite-v1.2.0/sqlite.mettle"
pkg sqlite v1.2.0
mk webfw v1.0.0 </dev/null
d="$SRC/webfw-v1.0.0"; mkdir -p "$d/templates"
printf 'import "mbuild/api";\n\nfn project() {\n  mb_package("webfw", "v1.0.0");\n}\n' > "$d/mbuild.mettle"
printf 'export fn webfw_name() -> string {\n  return "webfw";\n}\n' > "$d/webfw.mettle"
cat > "$d/init.rules" <<'EOF'
import "mbuild/init";

fn options() {
  mi_option("db", "sqlite", "database backend");
  mi_choice("db", "sqlite, memory");
  mi_option("port", "8080", "port of the dev server");
}

fn plan() {
  mi_dir("static");
  mi_template("templates/main.mettle.tmpl", "src/main.mettle");
  mi_template("templates/routes.mettle.tmpl", "src/routes.mettle");
  if (mi_opt("db") == "sqlite") { mi_dep("sqlite", "v1.2.0"); }
  mi_set("release", "optimize", "full");
  mi_command("serve", "run the dev server on port @@port@@", "return mb_mbuild(\"run -- --port @@port@@\");");
  mi_next("mbuild serve, then open http://localhost:@@port@@");
}
EOF
cat > "$d/templates/main.mettle.tmpl" <<'EOF'
import "std/io";
import "routes";

// @@project@@, started from @@package@@ @@package_version@@ (mbuild @@mbuild_version@@); @@@@ stays
fn main() -> int32 {
  print("@@project@@ serves on port " + routes_port() + "\n");
  return 0;
}
EOF
cat > "$d/templates/routes.mettle.tmpl" <<'EOF'
export fn routes_port() -> string {
  return "@@port@@";
}
EOF
printf '# webfw\n\n## What it is for\nsmall web apps.\n' > "$d/AGENT.rules"
pkg webfw v1.0.0

# --- comps: a library declaring a static component kv (mem, file)
echo '  mb_component("kv", "src/kv", "static", "mem, file");' | mk comps v1.0.0
mkdir -p "$SRC/comps-v1.0.0/src/kv"
for i in mem file; do
  printf 'export fn kv_get(k: string) -> string {\n  return "%s:" + k;\n}\n' $i > "$SRC/comps-v1.0.0/src/kv/$i.mettle"
done
printf 'import "kv";\n\nexport fn comps_get(k: string) -> string {\n  return kv_get(k);\n}\n' > "$SRC/comps-v1.0.0/comps.mettle"
pkg comps v1.0.0

# --- app: imports strutil and vecmath, declares only vecmath
A="$ROOT/app"; rm -rf "$A"; mkdir -p "$A/src"
printf 'import "mbuild/api";\n\nfn project() {\n  mb_package("app", "0.1.0");\n}\n\nfn deps() {\n  mb_dep("vecmath", "v0.1.0");\n}\n' > "$A/mbuild.mettle"
cat > "$A/src/main.mettle" <<'EOF'
import "std/io";
import "vecmath/vecmath";
import "strutil/strutil";

fn main() -> int32 {
  var a: Vec2 = { x: 3.0, y: 4.0 };
  var b: Vec2 = vm_scale(a, (float32)2.0);
  println("{vm_banner()} {su_version()} dot={vm_dot(a, b)} len={vm_len(a)}");
  return 0;
}
EOF
index
