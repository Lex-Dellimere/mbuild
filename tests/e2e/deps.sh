#!/bin/sh
# deps.sh: dependencies over the registry fixtures (tests/unit/deps_test.mettle and the CLI).
#   METTLE=dev-compiler sh tests/e2e/deps.sh   (scratch: $MBTEST_TMP)

set -u
here="$(cd "$(dirname "$0")/../.." && pwd)"
METTLE="${METTLE:-$here/../Mettle/bin/mettle}"
S="${MBTEST_TMP:-/tmp/mbuild-test-$USER/deps}"
rm -rf "$S"
mkdir -p "$S"
export LC_ALL=C NO_COLOR=1

pass=0
failed=0
ok() { pass=$((pass + 1)); echo "PASS $1"; }
bad() { failed=$((failed + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     | /' | head -30; }
check() { name="$1"; shift; if "$@"; then ok "$name"; else bad "$name" "$(cat "$S/last.out" 2>/dev/null)"; fi; }
has() { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
code_is() { [ "$(cat "$S/last.code")" = "$1" ]; }
# lockv DIR NAME: the version of NAME in DIR/mettle.lock
lockv() {
  awk -F'\t' -v m="$2" '$1 == "package" && $2 == m { print $3 }' "$1/mettle.lock" 2>/dev/null
}
# reqv DIR NAME: the version DIR/mettle.package requires of NAME
reqv() { sed -n "s/^require = $2 //p" "$1/mettle.package" 2>/dev/null; }
# regsha REGISTRY NAME VERSION: the sha256 of a release
regsha() { awk -F'\t' -v v="$3" '$1 == "release" && $2 == v { print $3 }' "$1/v1/packages/$2.txt"; }
tab="$(printf '\t')"

D="${DRV:-}"
if [ -z "$D" ]; then
  echo "== building the driver"
  sh "$here/tools/mcompile.sh" "$here/tests/unit/deps_test.mettle" -o "$S/drv" >"$S/dbuild.log" 2>&1 || { cat "$S/dbuild.log"; exit 1; }
  D="$S/drv"
fi
if [ -z "${MB:-}" ]; then
  sh "$here/tools/mcompile.sh" "$here/src/main.mettle" -o "$S/mbuild" >"$S/mbuild.log" 2>&1 ||
    { cat "$S/mbuild.log"; exit 1; }
  MB="$S/mbuild"
fi

F="$S/fx"
sh "${MAKE_REGISTRY:-$here/tests/fixtures/make-registry.sh}" "$F" >/dev/null || exit 1
R="$F/registry"
C="$S/corpfx"
sh "${MAKE_REGISTRY:-$here/tests/fixtures/make-registry.sh}" "$C" >/dev/null || exit 1
export MBUILD_HOME="$S/home"
export MBUILD_REGISTRY="$R"
export MBUILD_METTLE_LINUX="$METTLE"
mkdir -p "$MBUILD_HOME"

drv() { "$D" "$@" >"$S/last.out" 2>&1; echo $? >"$S/last.code"; }
mb() { (cd "$1" && shift && "$MB" "$@") >"$S/last.out" 2>&1; echo $? >"$S/last.code"; }
# proj DIR then lines on stdin: mb_dep*/mb_replace_* lines go to fn deps(), the rest to fn project(); src/main.mettle from $MAIN
proj() {
  rm -rf "$1"; mkdir -p "$1/src"
  awk -v name="$(basename "$1")" '
    /^mb_(dep|replace)/ { d = d "  " $0 "\n"; next }
    { p = p "  " $0 "\n" }
    END { printf "import \"mbuild/api\";\n\nfn project() {\n  mb_package(\"%s\", \"v0.1.0\");\n%s}\n\nfn deps() {\n%s}\n", name, p, d }
  ' >"$1/mbuild.mettle"
  printf '%s\n' "${MAIN:-fn main() -> int32 { return 0; \}}" >"$1/src/main.mettle"
}

# unit NAME: tests/unit/NAME.mettle built debug and --release, both runs agree
unit() { if out=$(METTLE="$METTLE" TMPDIR="$S" sh "$here/tools/mcheck.sh" "$here/tests/unit/$1.mettle" --run 2>&1); then ok "$1 ($(printf '%s\n' "$out" | sed -n 's/^\[run\] ok (.*: \(.*\))$/\1/p'))"; else bad "$1" "$out"; fi; }

echo "== unit tests"
unit semver_test

echo "== auto-add, mettle.package and mettle.lock"
P="$S/app"
MAIN='import "strutil/strutil";
import "vecmath/vecmath";
fn main() -> int32 { return su_ver() + vm_one(); }' proj "$P" <<'EOF'
mb_meta("description", "an app");
mb_meta("license", "MIT");
mb_dep("vecmath", "v0.2.0");
EOF
before=$(wc -l <"$P/mbuild.mettle")
drv "$P" auto strutil vecmath
check "auto exits 0" code_is 0
check "auto adds strutil" has "$S/last.out" "Adding strutil v1.1.0"
check "mbuild.mettle gained one line" [ "$(wc -l <"$P/mbuild.mettle")" -eq $((before + 1)) ]
check "mbuild.mettle declares strutil" has "$P/mbuild.mettle" 'mb_dep("strutil", "v1.1.0");'
cat >"$S/app.package" <<'EOF'
# mbuild writes this file from mbuild.mettle
name = app
version = 0.1.0
description = an app
license = MIT
require = strutil 1.1.0
require = vecmath 0.2.0
EOF
check "mettle.package: the package and its sorted requirements" \
  cmp -s "$P/mettle.package" "$S/app.package"
check "mettle.lock: the requirements" \
  sh -c 'grep -qx "require${1}strutil${1}1.1.0" "$0" && grep -qx "require${1}vecmath${1}0.2.0" "$0"' \
  "$P/mettle.lock" "$tab"
check "mettle.lock: strutil and its sha256" \
  grep -qx "package${tab}strutil${tab}1.1.0${tab}$(regsha "$R" strutil 1.1.0)" "$P/mettle.lock"
check "mettle.lock: vecmath 0.2.0" [ "$(lockv "$P" vecmath)" = 0.2.0 ]
check "installed into .mettle/packages" [ -f "$P/.mettle/packages/strutil-1.1.0/strutil.mettle" ]
check ".mbuild/deps links to it" \
  [ "$(readlink "$P/.mbuild/deps/strutil")" = "$P/.mettle/packages/strutil-1.1.0" ]
check "root mettle.deps block: itself" has "$P/mettle.deps" "app=."
check "root mettle.deps block: api" has "$P/mettle.deps" "mbuild=./.mbuild/api/mbuild"
check "mettle pkg's lines below the block" \
  sh -c 'sed -n "/^# <<< mbuild/,\$p" "$0" | grep -qx "strutil=.mettle/packages/strutil-1.1.0"' \
  "$P/mettle.deps"
drv "$P" ensure -v
check "second ensure: nothing installed" hasnt "$S/last.out" "Installed"
check "ensure: checksum and registry" \
  has "$S/last.out" "MOD strutil v1.1.0 sha256:$(regsha "$R" strutil 1.1.0) registry=default"
drv "$P" why strutil
check "why: head" has "$S/last.out" "strutil v1.1.0 (registry)"
check "why: required by mbuild.mettle" has "$S/last.out" "  mbuild.mettle (v1.1.0)"
check "why: required by vecmath" has "$S/last.out" "  vecmath 0.2.0 (1.1.0)"
check "why: import" has "$S/last.out" "  src/main.mettle"
drv "$P" deps
check "deps: from the registry" has "$S/last.out" "strutil v1.1.0 (registry)"

echo "== an mbuild.lock"
P="$S/oldlock"
proj "$P" <<'EOF'
mb_dep("strutil", "v1.0.0");
EOF
printf '# mbuild.lock: generated by mbuild. Commit it.\nstrutil v1.0.0 default sha256:%064d\n' 0 \
  >"$P/mbuild.lock"
drv "$P" ensure --locked
check "--locked with no mettle.package fails" code_is 1
check "... saying why" \
  has "$S/last.out" "error: mettle.package does not match mbuild.mettle, and --locked forbids changing it"
check "... and keeps mbuild.lock" [ -f "$P/mbuild.lock" ]
drv "$P" ensure
check "a project with an mbuild.lock loses it" [ ! -e "$P/mbuild.lock" ]
check "... with a note" \
  has "$S/last.out" "note: removed mbuild.lock: mettle pkg keeps the versions in mettle.lock"
check "... and gets a mettle.lock" [ "$(lockv "$P" strutil)" = 1.0.0 ]
drv "$P" ensure --locked
check "--locked passes when nothing changes" code_is 0

echo "== major versions"
P="$S/cross"
proj "$P" <<'EOF'
mb_dep("old", "v1.0.0");
mb_dep("new2", "v1.0.0");
EOF
drv "$P" ensure
check "two major versions below the requirements exit 1" code_is 1
check "... as mettle pkg says" has "$S/last.out" "error: mettle pkg install: "
check "... and no mettle.lock" [ ! -f "$P/mettle.lock" ]
L="$S/apilib2"
proj "$L" <<'EOF'
mb_dep("apilib", "v2.0.0");
EOF
P="$S/major"
proj "$P" <<'EOF'
mb_dep("apilib", "v1.0.0");
mb_dep_path("apilib2", "../apilib2");
EOF
drv "$P" ensure
check "a path package requiring another major version exits 1" code_is 1
check "... naming both" \
  has "$S/last.out" "error: apilib: mbuild.mettle requires 1.0.0 and path package apilib2 requires 2.0.0, and a program holds one major version of a package"

echo "== replace version"
P="$S/repv"
proj "$P" <<'EOF'
mb_dep("old", "v1.0.0");
mb_replace_version("apilib", "v1.2.0");
EOF
drv "$P" ensure
check "replace version builds" code_is 0
check "replace version: mettle.package requires it" [ "$(reqv "$P" apilib)" = 1.2.0 ]
check "replace version selected" has "$S/last.out" "MOD apilib v1.2.0 "
check "replace version kind" has "$S/last.out" "replaced=version"
check "replace version locked" [ "$(lockv "$P" apilib)" = 1.2.0 ]
drv "$P" why apilib
check "why: replaced" has "$S/last.out" "apilib => v1.2.0 (replaced)"

echo "== replace path"
mkdir -p "$S/strutil-local"
cat >"$S/strutil-local/strutil.mettle" <<'EOF'
export fn su_ver() -> int32 { return 999; }
export fn su_shout(s: string) -> string { return s + "?"; }
export fn su_twice(s: string) -> string { return s + "~" + s; }
EOF
P="$S/repp"
MAIN='import "std/io";
import "textfmt/textfmt";
fn main() -> int32 { println(tf_banner("x")); return 0; }' proj "$P" <<'EOF'
mb_dep("textfmt", "v0.1.0");
mb_replace_path("strutil", "../strutil-local");
EOF
drv "$P" ensure
check "replace path builds" code_is 0
check "replace path kind" has "$S/last.out" "replaced=path dir=$S/strutil-local"
check "replace path link" [ "$(readlink "$P/.mbuild/deps/strutil")" = "$S/strutil-local" ]
check "replace path: not in mettle.package" [ -z "$(reqv "$P" strutil)" ]
mb "$P" run
check "replace path: a registry package keeps the registry's strutil" has "$S/last.out" "x!x!"

echo "== local replacement"
P="$S/repl"
proj "$P" <<'EOF'
mb_dep("textfmt", "v0.1.0");
EOF
drv "$P" ensure
cp "$P/mettle.package" "$S/repl.package"
cp "$P/mettle.lock" "$S/repl.lock"
printf 'import "mbuild/api";\n\nfn local() {\n  mb_replace_path("strutil", "../strutil-local");\n}\n' >"$P/mbuild.local.mettle"
drv "$P" ensure
check "local replace builds" code_is 0
check "local replace note" \
  has "$S/last.out" "note: using replacements from mbuild.local.mettle (strutil); mettle.package and mettle.lock are left as they are"
check "local replace: mettle.package unchanged" cmp -s "$P/mettle.package" "$S/repl.package"
check "local replace: mettle.lock unchanged" cmp -s "$P/mettle.lock" "$S/repl.lock"
check "local replace: the link" [ "$(readlink "$P/.mbuild/deps/strutil")" = "$S/strutil-local" ]
rm "$P/mbuild.local.mettle"
drv "$P" ensure
check "local replace gone: back to the package" \
  [ "$(readlink "$P/.mbuild/deps/strutil")" = "$P/.mettle/packages/strutil-1.1.0" ]

echo "== outdated"
P="$S/outd"
proj "$P" <<'EOF'
mb_dep("apilib", "v1.0.0");
EOF
drv "$P" outdated
check "outdated row" \
  sh -c "tr -s ' ' <'$S/last.out' | grep -qxF 'apilib 1.0.0 1.2.0 2.0.0 (new major) mbuild.mettle'"
drv "$P" plan
check "plan in the major version" \
  has "$S/last.out" "PLAN apilib v1.0.0 -> v1.2.0 compatible [v1.2.0 v1.1.0]"
check "plan new major version" has "$S/last.out" "LINE apilib v2.0.0"
drv "$P" api apilib v1.0.0 v1.2.0
check "api report from installed versions" has "$S/last.out" "removed  fn al_mul"

echo "== mettle minimum"
P="$S/minimum"
proj "$P" <<'EOF'
mb_dep("needs", "v0.9.0");
EOF
drv "$P" mettle
check "minimum" has "$S/last.out" "MIN v0.17.0 | needs v0.9.0"
check "minimum met" has "$S/last.out" "METTLE OK"

echo "== registries"
P="$S/pin"
proj "$P" <<EOF
mb_registry("corp", "$C/registry");
mb_dep_from("corp", "strutil", "v1.0.0");
EOF
drv "$P" ensure
check "pinned registry used" \
  has "$S/last.out" "MOD strutil v1.0.0 sha256:$(regsha "$C/registry" strutil 1.0.0) registry=corp"
P="$S/dflt"
proj "$P" <<'EOF'
mb_dep("strutil", "v1.0.0");
EOF
drv "$P" ensure
check "unpinned: default" has "$S/last.out" "registry=default"
P="$S/tworeg"
proj "$P" <<EOF
mb_registry("corp", "$C/registry");
mb_registry("corp2", "$R");
mb_dep_from("corp", "strutil", "v1.0.0");
mb_dep_from("corp2", "zero", "v0.1.0");
EOF
drv "$P" ensure
check "two registries exit 1" code_is 1
check "... saying mettle pkg reads one" \
  has "$S/last.out" "error: mbuild.mettle takes packages from registries corp and corp2, and mettle pkg reads one"

echo "== version specs"
P="$S/yank"
proj "$P" <<'EOF'
mb_dep("yanky", "latest");
EOF
drv "$P" ensure
check "latest skips yanked" [ "$(reqv "$P" yanky)" = 1.0.0 ]
check "latest stays in mbuild.mettle" has "$P/mbuild.mettle" 'mb_dep("yanky", "latest");'
P="$S/spec"
proj "$P" <<'EOF'
mb_dep("strutil", "v1.0.0");
EOF
drv "$P" ensure
sed -i 's/"v1.0.0"/"v1"/' "$P/mbuild.mettle"
drv "$P" ensure
check "v1 keeps the version mettle.package requires" [ "$(reqv "$P" strutil)" = 1.0.0 ]
sed -i 's/"v1"/"v1.1"/' "$P/mbuild.mettle"
drv "$P" ensure
check "v1.1 takes the newest it accepts" [ "$(reqv "$P" strutil)" = 1.1.0 ]
sed -i 's/"v1.1"/"v1.0.0"/' "$P/mbuild.mettle"
drv "$P" ensure
check "v1.0.0 is a minimum: 1.1.0 stays" [ "$(reqv "$P" strutil)" = 1.1.0 ]

echo "== mettle pkg failures"
P="$S/sum"
proj "$P" <<'EOF'
mb_dep("badsum", "v1.0.0");
EOF
drv "$P" ensure
check "a failed install exits 1" code_is 1
check "... with mettle pkg's error" has "$S/last.out" "error: mettle pkg install: badsum-1.0.0"

echo "== fetch"
P="$S/off"
proj "$P" <<'EOF'
mb_dep("textfmt", "v0.1.0");
EOF
cp -r "$F" "$S/fx2"
MBUILD_REGISTRY="$S/fx2/registry" drv "$P" fetch
check "fetch" has "$S/last.out" "Fetched 2 package(s); builds now need no network"
rm -rf "$S/fx2" "$P/.mbuild"
MBUILD_REGISTRY="$S/fx2/registry" drv "$P" ensure
check "after fetch, the registry gone" code_is 0
check "... the links come back" [ -f "$P/.mbuild/deps/strutil/strutil.mettle" ]

echo "== errors and edits"
P="$S/miss"
proj "$P" </dev/null
drv "$P" add-missing nosuch
check "no such package" has "$S/last.out" "note: the registry has no package named nosuch"
check "no such package: not added" has "$S/last.out" "ADDED 0"
P="$S/branch"
proj "$P" <<'EOF'
mb_dep("strutil", "main");
EOF
drv "$P" ensure
check "branch spec refused" \
  has "$S/last.out" 'error: strutil: `main` is not a version (v1.2.3, v1.2, v1 or latest)'
P="$S/typo"
proj "$P" <<'EOF'
mb_dep("strutl", "v1.0.0");
EOF
drv "$P" ensure
check "unknown package" has "$S/last.out" "has no package named strutl"
P="$S/strutil"
proj "$P" <<'EOF'
mb_dep("strutil", "v1.0.0");
EOF
drv "$P" ensure
check "a package depending on its own name exits 1" code_is 1
check "... says so" \
  has "$S/last.out" "error: package strutil depends on a package named strutil (itself)"
check "... help says to rename" has "$S/last.out" "help: rename one of them"
proj "$P" <<'EOF'
mb_dep_path("strutil", "../raize_web");
EOF
drv "$P" ensure
check "a path dependency with its own name exits 1" code_is 1
check "... says so" \
  has "$S/last.out" "error: package strutil depends on a package named strutil (itself)"
proj "$P" <<'EOF'
mb_dep("vecmath", "v0.2.0");
EOF
drv "$P" ensure
check "a registry dependency leading back to it exits 1" code_is 1
check "... says so" \
  has "$S/last.out" "error: package strutil depends on a package named strutil (itself)"
proj "$S/mid" <<'EOF'
mb_dep_path("strutil", "../strutil");
EOF
sed -i 's/"mid"/"loop"/' "$S/mid/mbuild.mettle"
proj "$P" <<'EOF'
mb_dep_path("loop", "../mid");
EOF
drv "$P" ensure
check "a path dependency leading back to it exits 1" code_is 1
check "... names the chain" has "$S/last.out" "error: package strutil depends on a package named strutil (itself), through strutil -> loop -> strutil"
P="$S/edit"
proj "$P" <<'EOF'
mb_dep("apilib", "v1.0.0");
EOF
drv "$P" get apilib@v1.1
check "get partial" has "$P/mbuild.mettle" 'mb_dep("apilib", "v1.1.0");'
check "get installs" [ "$(lockv "$P" apilib)" = 1.1.0 ]
drv "$P" get zero
check "get latest adds" has "$P/mbuild.mettle" 'mb_dep("zero", "v0.2.0");'
mb "$P" update
check "update in the major version" [ "$(lockv "$P" apilib)" = 1.2.0 ]
drv "$P" remove zero
check "remove" hasnt "$P/mbuild.mettle" '"zero"'
check "remove: not required" [ -z "$(reqv "$P" zero)" ]
check "remove: not installed" [ -z "$(lockv "$P" zero)" ]
drv "$P" tidy
check "tidy drops unused" hasnt "$P/mbuild.mettle" '"apilib"'
P="$S/apilib"
MAIN='export fn al_add(a: int32, b: int32) -> int32 { return a + b; }' proj "$P" </dev/null
drv "$P" breaks apilib v1.1.5
check "publish check: removed export" has "$S/last.out" "removed  fn al_mul"
check "publish check: new line" has "$S/last.out" "a breaking change needs a new line: publish v2.0.0"

echo "== get, update, --locked"
P="$S/getup"
MAIN='import "vecmath/vecmath";
fn main() -> int32 { return vm_one(); }' proj "$P" <<'EOF'
mb_dep("vecmath", "v0.1.0");
EOF
drv "$P" ensure
check "strutil 1.0.0 under vecmath 0.1.0" [ "$(lockv "$P" strutil)" = 1.0.0 ]
drv "$P" deps --tree
check "tree: vecmath with its C" \
  has "$S/last.out" '`-- vecmath v0.1.0 (registry) [native: C; c libs: m]'
check "tree: strutil under vecmath" has "$S/last.out" '    `-- strutil v1.0.0 (registry)'
drv "$P" get vecmath@v0.2.0
check "get: mbuild.mettle" has "$P/mbuild.mettle" 'mb_dep("vecmath", "v0.2.0");'
check "get: strutil moves with it" [ "$(lockv "$P" strutil)" = 1.1.0 ]
check "get: says so" has "$S/last.out" "Installed strutil 1.1.0"
cp "$P/mettle.package" "$S/getup.package"
cp "$P/mbuild.mettle" "$S/getup.mettle"
drv "$P" get strutil@v2
check "get of a version the registry lacks exits 1" code_is 1
check "... and names the versions" \
  has "$S/last.out" "has no version of strutil that v2 accepts (it has 1.1.0, 1.0.0)"
check "... mbuild.mettle unchanged" cmp -s "$P/mbuild.mettle" "$S/getup.mettle"
check "... mettle.package unchanged" cmp -s "$P/mettle.package" "$S/getup.package"
drv "$P" get strutil@v1
check "get @v1 takes the newest v1" has "$P/mbuild.mettle" 'mb_dep("strutil", "v1.1.0");'
drv "$P" get strutil@v1.9.0
check "unknown version fails" code_is 1
check "unknown version lists the versions" \
  has "$S/last.out" "the registry has no strutil 1.9.0 (it has 1.1.0, 1.0.0)"
# the compiler resolves imports through the mettle.deps mbuild and mettle pkg write.
printf 'import "std/io";\nimport "strutil/strutil";\nimport "vecmath/vecmath";\nfn main() -> int32 {\n  println(su_twice(vm_banner()));\n  println(su_version());\n  return 0;\n}\n' >"$P/check.mettle"
( cd "$P" && "$METTLE" --build check.mettle -o "$S/check" && "$S/check" ) >"$S/last.out" 2>&1
check "the compiler resolves through mettle.deps" has "$S/last.out" "vecmath!vecmath!"
check "and sees the selected strutil" has "$S/last.out" "strutil v1.1.0"
rm "$P/check.mettle"
P="$S/upd"
proj "$P" <<'EOF'
mb_dep("apilib", "v1.0.0");
EOF
mb "$P" update
check "update stays in the major version" has "$P/mbuild.mettle" 'mb_dep("apilib", "v1.2.0");'
check "update names the new major version" \
  has "$S/last.out" "Newer apilib v2.0.0 is a new compatibility line (v2): \`mbuild update --major apilib\`"
mb "$P" update --major
check "update --major" has "$P/mbuild.mettle" 'mb_dep("apilib", "v2.0.0");'
check "update --major: says so" has "$S/last.out" "Updated apilib v1.2.0 -> v2.0.0"
check "update --major: mettle.package" [ "$(reqv "$P" apilib)" = 2.0.0 ]
mb "$P" update
check "then up to date" has "$S/last.out" "Checked dependencies are up to date"
P="$S/getup"
cp "$P/mbuild.mettle" "$S/getup.mettle"
drv "$P" get zero --locked
check "get --locked fails" code_is 1
check "get --locked says why" has "$S/last.out" "--locked forbids it"
check "get --locked leaves mbuild.mettle" cmp -s "$P/mbuild.mettle" "$S/getup.mettle"
drv "$P" ensure --locked
check "ensure --locked passes when nothing changes" code_is 0
drv "$P" why nothere
check "why of a non-dependency" has "$S/last.out" "error: nothere is not in the build"

echo "== path packages"
L="$S/mylib"
proj "$L" <<'EOF'
mb_dep("zero", "v0.1.0");
EOF
rm -rf "$L/src"
printf 'import "zero/zero";\nexport fn ml() -> int32 { return z_one(); }\n' >"$L/mylib.mettle"
P="$S/pathapp"
MAIN='import "std/io";
import "mylib/mylib";
fn main() -> int32 { println("ml={ml()}"); return 0; }' proj "$P" <<'EOF'
mb_dep_path("mylib", "../mylib");
EOF
drv "$P" ensure
check "path package: ensure" code_is 0
check "path package: DepModule" has "$S/last.out" "MOD mylib   registry= path=1 man=1"
check "its dependencies are installed" [ "$(lockv "$P" zero)" = 0.1.0 ]
check "... and required in the root's mettle.package" [ "$(reqv "$P" zero)" = 0.1.0 ]
check "root mettle.deps names it" has "$P/mettle.deps" "mylib=../mylib"
check "it gets a mettle.deps" has "$L/mettle.deps" "zero=../pathapp/.mettle/packages/zero-0.1.0"
( cd "$P" && "$METTLE" --build src/main.mettle -o "$S/pathapp.bin" && "$S/pathapp.bin" ) >"$S/last.out" 2>&1
check "path package: the program runs" has "$S/last.out" "ml=1"

echo "== mettle.deps lines mbuild does not manage"
P="$S/unmanaged"
proj "$P" </dev/null
mkdir -p "$S/foo"
printf 'export fn f5() -> int32 { return 5; }\n' >"$S/foo/foo.mettle"
drv "$P" ensure
echo 'foo=../foo' >>"$P/mettle.deps"
drv "$P" ensure
check "unmanaged line warning" has "$S/last.out" "warning: mettle.deps:5: foo=../foo is not managed by mbuild (its dependencies and C code are ignored)"
check "unmanaged line help" has "$S/last.out" 'help: run mbuild tidy to move it into mbuild.mettle as mb_dep_path("foo", "../foo");'
drv "$P" adopt
check "adopt" has "$S/last.out" "Adopted foo = ../foo from mettle.deps"
check "adopt writes mb_dep_path" has "$P/mbuild.mettle" 'mb_dep_path("foo", "../foo");'
check "adopt: into fn deps()" [ "$(sed -n 8p "$P/mbuild.mettle")" = '  mb_dep_path("foo", "../foo");' ]
drv "$P" ensure
check "adopted: a path package" has "$S/last.out" "MOD foo   registry= path=1 man=0"
check "adopted: no warning" hasnt "$S/last.out" "not managed"

echo "== with mbuild"
P="$S/b-app"
MAIN='import "strutil/strutil";
import "vecmath/vecmath";
fn main() -> int32 { return 0; }' proj "$P" <<'EOF'
mb_dep("vecmath", "v0.2.0");
EOF
mb "$P" build
check "build: auto-add" has "$S/last.out" "Adding strutil v1.1.0"
mb "$P" build -v
check "build: second is Fresh" has "$S/last.out" "Fresh"
check "build: nothing installed" hasnt "$S/last.out" "Installed"
P="$S/b-nosuch"
MAIN='import "nosuch/x";
fn main() -> int32 { return 0; }' proj "$P" </dev/null
mb "$P" build
check "build: E0006" has "$S/last.out" "E0006"
check "build: no registry note" has "$S/last.out" "note: the registry has no package named nosuch"
L="$S/blib"
proj "$L" </dev/null
rm -rf "$L/src"
printf 'export fn bl() -> int32 { return 4; }\n' >"$L/blib.mettle"
mb "$L" check
check "a path package built on its own has its own API file" [ -f "$L/.mbuild/api/mbuild/api.mettle" ]
P="$S/b-pathapp"
MAIN='import "blib/blib";
fn main() -> int32 { return bl() - 4; }' proj "$P" <<'EOF'
mb_dep_path("blib", "../blib");
EOF
mb "$P" run
check "a path package with its own API file: one API" code_is 0
check "... no duplicate declaration" hasnt "$S/last.out" "Duplicate declaration"

echo "== import roots"
L="$S/mistplot"
proj "$L" <<'EOF2'
mb_meta("description", "plots");
mb_meta("license", "MIT");
mb_import_root("src");
EOF2
rm "$L/src/main.mettle"
mkdir -p "$L/src/core" "$L/tools" "$L/cmd/render"
printf 'export fn scale(x: int32) -> int32 { return x * 2; }\n' >"$L/src/core/scale.mettle"
printf 'import "mistplot/core/scale";\nexport fn plot(x: int32) -> int32 { return scale(x) + 1; }\n' >"$L/src/plot.mettle"
printf 'export fn gen_x() -> int32 { return 0; }\n' >"$L/tools/gen.mettle"
printf 'export fn mp_one() -> int32 { return 1; }\n' >"$L/src/mistplot.mettle"
echo MIT >"$L/LICENSE"
mb "$L" check
check "a package imports its own files from its import root" code_is 0
check "its mettle.deps maps it to the import root" has "$L/mettle.deps" "mistplot=./src"
printf 'import "mistplot/core/scale";\nfn main() -> int32 { return scale(2) - 4; }\n' >"$L/src/scale_test.mettle"
( cd "$L" && "$METTLE" --build src/scale_test.mettle -o "$S/scale_test.bin" && "$S/scale_test.bin" ) >"$S/last.out" 2>&1; echo $? >"$S/last.code"
check "plain mettle resolves the package's own imports through mettle.deps" code_is 0
rm "$L/src/scale_test.mettle"
mkdir -p "$L/integrations"
printf '# for scripts that call mettle directly\nmistplot=../src\nhelper=../nowhere\n' >"$L/integrations/mettle.deps"
cp "$L/integrations/mettle.deps" "$S/nested.keep"
printf 'import "mistplot/plot";\nfn main() -> int32 { return plot(1) - 3; }\n' >"$L/integrations/smoke.mettle"
mb "$L" check
check "a nested mettle.deps: no warning" hasnt "$S/last.out" "mettle.deps"
mb "$L" tidy
check "a nested mettle.deps: tidy leaves it alone" sh -c 'cmp -s "$0/nested.keep" "$1/integrations/mettle.deps" && ! grep -qF "mettle.deps" "$0/last.out"' "$S" "$L"
( cd "$L/integrations" && "$METTLE" --build smoke.mettle -o "$S/smoke.bin" && "$S/smoke.bin" ) >"$S/last.out" 2>&1; echo $? >"$S/last.code"
check "a nested mettle.deps still serves plain mettle" code_is 0
rm -r "$L/integrations"
P="$S/plotapp"
MAIN='import "mistplot/plot";
fn main() -> int32 { return plot(3) - 7; }' proj "$P" <<'EOF2'
mb_dep_path("mistplot", "../mistplot");
EOF2
mb "$P" run
check "a path package with an import root" code_is 0
check "root mettle.deps: the path package's import root" has "$P/mettle.deps" "mistplot=../mistplot/src"
printf 'import "mistplot/plt";\nfn main() -> int32 { return 0; }\n' >"$P/src/main.mettle"
mb "$P" build
check "a wrong file is looked up below the import root" has "$S/last.out" "help: did you mean \`mistplot/plot\`?"
mkdir -p "$S/mpinit"
mb "$S/mpinit" init mistplot --package
check "init --package: no AGENT.rules" [ ! -e "$S/mpinit/AGENT.rules" ]
cp -r "$S/mpinit/init.rules" "$S/mpinit/templates" "$L/"
printf 'import "std/io";\nimport "mistplot/plot";\nfn main() -> int32 { println("render {plot(5)}"); return 0; }\n' >"$L/cmd/render/main.mettle"
mb "$L" registry init "$S/plotreg"
mb "$L" publish --to "$S/plotreg"
check "publish a package with an import root" has "$S/last.out" "Published mistplot v0.1.0"
check "a release line in the registry" \
  grep -q "^release${tab}0.1.0${tab}" "$S/plotreg/v1/packages/mistplot.txt"
check "the archive holds the import root's files at its root" \
  sh -c 'tar -tf "$0" | sed "s|^\./||" | grep -qx core/scale.mettle' \
  "$S/plotreg/v1/archives/mistplot-0.1.0.tar"
rm -r "$L/tools"
sed -i 's/v0.1.0/v0.1.1/' "$L/mbuild.mettle"
mb "$L" publish --to "$S/plotreg"
check "the API is what the import root holds" has "$S/last.out" "Published mistplot v0.1.1"
sed -i 's/v0.1.1/v0.1.2/' "$L/mbuild.mettle"
printf 'export fn scale2(x: int32) -> int32 { return x * 2; }\n' >"$L/src/core/scale.mettle"
mb "$L" publish --to "$S/plotreg"
check "a removal below the import root breaks" has "$S/last.out" "removed  fn scale(x: int32) -> int32"
MBUILD_REGISTRY="$S/plotreg"
P="$S/plotreg-app"
MAIN='import "std/io";
import "mistplot/plot";
fn main() -> int32 { println("app {plot(1)}"); return 0; }' proj "$P" <<'EOF2'
mb_dep("mistplot", "v0.1.0");
mb_dep_bin("mistplot", "render");
EOF2
mb "$P" run
check "a registry package with an import root" has "$S/last.out" "app 3"
check "root mettle.deps: the installed package" \
  has "$P/mettle.deps" "mistplot=.mettle/packages/mistplot-0.1.0"
check "a registry package's bin is built" has "$S/last.out" "Compiling mistplot/render (linux, debug)"
check "... beside the project's bins" sh -c '"$0/build/linux/debug/render" | grep -qx "render 11"' "$P"
mb "$P" deps
check "deps names the bins built here" has "$S/last.out" "[bins built here: render]"
MBUILD_REGISTRY="$R"

echo "== path dependencies with a version"
# meta DIR NAME: what publish needs, a description, a license and NAME.mettle
meta() {
  sed -i 's|^  mb_package(.*$|&\n  mb_meta("description", "raize");\n  mb_meta("license", "MIT");|' \
    "$1/mbuild.mettle"
  echo MIT >"$1/LICENSE"
  printf 'export fn %s_x() -> int32 { return 1; }\n' "$2" >"$1/$2.mettle"
}
# member ARCHIVE FILE: a file of a published archive
member() { tar -xOf "$1" "$2" 2>/dev/null || tar -xOf "$1" "./$2"; }
V="$S/raize"
rm -rf "$V" "$S/pvreg"
mkdir -p "$V"
mb "$V" init raize --package
meta "$V" raize
for n in core signal; do
  mkdir -p "$V/libs/$n"
  mb "$V/libs/$n" init "raize_$n" --package
  meta "$V/libs/$n" "raize_$n"
  rm "$V/libs/$n/src/main.mettle"
done
sed -i 's|^fn deps() {|fn deps() {\n  mb_dep_path_v("raize_core", "../core", "v0.1.0");|' "$V/libs/signal/mbuild.mettle"
sed -i 's|^fn deps() {|fn deps() {\n  mb_dep_path_v("raize_signal", "libs/signal", "v0.1.0");\n  mb_dep_path_v("raize_core", "libs/core", "v0.1.0");|' "$V/mbuild.mettle"
mb "$V" build
check "mb_dep_path_v builds from the path" code_is 0
mb "$V" deps
check "deps shows its version and path" sh -c 'grep -qx "raize_signal v0.1.0 (path libs/signal)" "$0" && grep -qx "raize_core v0.1.0 (path libs/core)" "$0"' "$S/last.out"
check "... and not in mettle.package" sh -c '! grep -q raize_ "$0/mettle.package" 2>/dev/null' "$V"
sed -i 's/"raize_core", "0.1.0"/"raize_core", "0.0.9"/' "$V/libs/core/mbuild.mettle"
mb "$V" build
check "an older path package is an error" eval 'code_is 1 && has "$S/last.out" "error: raize_core: libs/core is v0.0.9, but mbuild.mettle requires v0.1.0"'
sed -i 's/"raize_core", "0.0.9"/"raize_core", "1.0.0"/' "$V/libs/core/mbuild.mettle"
mb "$V" build
check "... and so is another line" has "$S/last.out" "error: raize_core: libs/core is v1.0.0, but mbuild.mettle requires v0.1.0"
sed -i 's/"raize_core", "1.0.0"/"raize_core", "0.1.0"/' "$V/libs/core/mbuild.mettle"
mb "$V" get raize_core@v0.2.0
check "get checks the path package first" eval 'code_is 1 && grep -q "\"libs/core\", \"v0.1.0\")" "$V/mbuild.mettle"'
mb "$V" registry init "$S/pvreg"
mb "$V" publish --to "$S/pvreg"
check "publish names an unpublished path package and the flag" eval 'code_is 1 && has "$S/last.out" "raize_signal v0.1.0 (libs/signal) is not in" && has "$S/last.out" "publish it first, or pass --with-path-deps"'
mb "$V/libs/core" publish --to "$S/pvreg"
mb "$V" publish --to "$S/pvreg" --with-path-deps
check "--with-path-deps publishes them first" code_is 0
check "... in dependency order, skipping a published one" sh -c 'grep -E "^ *(Published|Skipping)" "$0" | sed "s/ to .*//; s/: already.*//" | tr -s " " | tr "\n" "|" | grep -qx " Skipping raize_core v0.1.0 (../core)| Published raize_signal v0.1.0| Skipping raize_core v0.1.0 (libs/core)| Published raize v0.1.0|"' "$S/last.out"
member "$S/pvreg/v1/archives/raize-0.1.0.tar" mettle.package >"$S/raize.package"
member "$S/pvreg/v1/archives/raize_signal-0.1.0.tar" mettle.package >"$S/signal.package"
check "the published mettle.package requires versions" sh -c \
  'grep -qx "require = raize_core 0.1.0" "$0" && grep -qx "require = raize_signal 0.1.0" "$0"' \
  "$S/raize.package"
check "... and so does the path package's" grep -qx "require = raize_core 0.1.0" "$S/signal.package"
check "the root archive leaves the nested packages out" \
  sh -c '! tar -tf "$0/pvreg/v1/archives/raize-0.1.0.tar" | grep -q libs/' "$S"
mkdir -p "$V/integrations/x"
mb "$V/integrations/x" init raize_x --package
meta "$V/integrations/x" raize_x
sed -i 's|mb_package("raize_x", "0.1.0");|mb_package("raize_x", "");\n  mb_version_from("../..");|; s|^fn deps() {|fn deps() {\n  mb_dep_path_v("raize", "../..", "");|' "$V/integrations/x/mbuild.mettle"
mb "$V/integrations/x" publish --to "$S/pvreg"
check "mb_version_from: the version of the package there" has "$S/last.out" "Published raize_x v0.1.0"
member "$S/pvreg/v1/archives/raize_x-0.1.0.tar" mettle.package >"$S/x.package"
check "... and \"\" follows the path package" sh -c \
  'grep -qx "version = 0.1.0" "$0" && grep -qx "require = raize 0.1.0" "$0"' "$S/x.package"

echo "== undeclared transitive dependencies"
T="$S/tx"
rm -rf "$T"
mkdir -p "$T/cryptex/src" "$T/session/src" "$T/app/src"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("crypto", "v0.1.0");\n  mb_import_root("src");\n}\n' >"$T/cryptex/mbuild.mettle"
printf 'export fn cr() -> int32 { return 1; }\n' >"$T/cryptex/src/crypto.mettle"
printf 'export fn xx() -> int32 { return 0; }\n' >"$T/cryptex/src/extra.mettle"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("session", "v0.1.0");\n  mb_import_root("src");\n}\nfn deps() {\n  mb_dep_path("crypto", "../cryptex");\n}\n' >"$T/session/mbuild.mettle"
printf 'import "crypto/crypto";\nexport fn se() -> int32 { return cr(); }\n' >"$T/session/src/session.mettle"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("raize_session", "v0.1.0");\n}\nfn deps() {\n  mb_dep_path("session", "../session");\n}\n' >"$T/app/mbuild.mettle"
printf 'import "crypto/crypto";\nimport "session/session";\nfn main() -> int32 { return cr() + se() - 2; }\n' >"$T/app/src/main.mettle"
mb "$T/app" check
check "an undeclared transitive path package is an error" code_is 1
check "... saying it is not a dependency" has "$S/last.out" "src/main.mettle:1: crypto is imported here but isn't a dependency of raize_session"
check "... and how it got there" has "$S/last.out" "note: it reaches raize_session through session (path ../cryptex)"
check "... and what to add" has "$S/last.out" 'help: add to fn deps(): mb_dep_path("crypto", "../cryptex");'
check "... not a missing file" hasnt "$S/last.out" "has no file"
mb "$T/app" tidy
check "tidy adds the path dependency" has "$T/app/mbuild.mettle" 'mb_dep_path("crypto", "../cryptex");'
mb "$T/app" check
check "... and the project builds" code_is 0
printf 'import "crypto/crpto";\nfn main() -> int32 { return 0; }\n' >"$T/app/src/main.mettle"
mb "$T/app" check
check "a missing file in a package with an import root" has "$S/last.out" "crypto (path $T/cryptex) has no file 'crpto.mettle'"
check "... suggests a name from the import root" has "$S/last.out" "help: did you mean \`crypto/crypto\`?"
check "... lists the files of the import root" has "$S/last.out" "note: the .mettle files there: crypto.mettle, extra.mettle"
P="$S/txreg"
MAIN='import "strutil/nope";
fn main() -> int32 { return 0; }' proj "$P" <<'EOF2'
mb_dep("vecmath", "v0.2.0");
EOF2
mb "$P" check
check "an undeclared transitive registry package is an error" code_is 1
check "... saying it is not a dependency" has "$S/last.out" "src/main.mettle:1: strutil is imported here but isn't a dependency of txreg"
check "... and how it got there" has "$S/last.out" "note: it reaches txreg through vecmath (v1.1.0)"
check "... and what to add" has "$S/last.out" 'help: add to fn deps(): mb_dep("strutil", "v1.1.0");'
printf 'import "strutil/strutil";\nfn main() -> int32 { return 0; }\n' >"$P/src/main.mettle"
mb "$P" tidy
check "tidy adds the registry dependency" has "$P/mbuild.mettle" 'mb_dep("strutil", "v1.1.0");'

echo "== a dependency's -I directories"
T="$S/inc"
rm -rf "$T"
mkdir -p "$T/lib/src" "$T/lib/ports/host/port" "$T/app/src"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("plib", "v0.1.0");\n  mb_import_root("src");\n  mb_flags("-I,ports/host");\n}\n' >"$T/lib/mbuild.mettle"
printf 'export fn pv() -> int32 { return 7; }\n' >"$T/lib/ports/host/port/val.mettle"
printf 'export fn hv() -> int32 { return 1; }\n' >"$T/lib/ports/host/hostinfo.mettle"
printf 'import "port/val";\nimport "hostinfo";\nexport fn lv() -> int32 { return pv() + hv(); }\n' >"$T/lib/src/plib.mettle"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("incapp", "v0.1.0");\n}\nfn deps() {\n  mb_dep_path("plib", "../lib");\n}\n' >"$T/app/mbuild.mettle"
printf 'import "plib/plib";\nfn main() -> int32 { return lv() - 8; }\n' >"$T/app/src/main.mettle"
mb "$T/app" run
check "a dependency's -I directory reaches the build" code_is 0
check "... with no registry lookup for its folders" hasnt "$S/last.out" "no registry has a package named port"
check "... its folders are in the project's mettle.deps" has "$T/app/mettle.deps" "port=../lib/ports/host/port"
check "... and not in the package's, where they would beat its -I" hasnt "$T/lib/mettle.deps" "port="
mkdir -p "$T/app/port"
mb "$T/app" build
check "a folder of the project keeps its name" hasnt "$T/app/mettle.deps" "port="

echo "== a dependency's mbuild.mettle may only declare things"
T="$S/dd"
rm -rf "$T"
mkdir -p "$T/app/src" "$T/ev/src"
printf 'import "mbuild/api";\nfn project() {\n  mb_package("app", "v0.1.0");\n  mb_bin("app", "src/main.mettle");\n}\nfn deps() {\n  mb_dep_path("ev", "../ev");\n}\n' >"$T/app/mbuild.mettle"
printf 'import "ev/ev";\nfn main() -> int32 { return ev(); }\n' >"$T/app/src/main.mettle"
printf 'export fn ev() -> int32 { return 0; }\n' >"$T/ev/src/ev.mettle"
evil() { printf 'import "mbuild/api";\n%b\nfn project() {\n  mb_package("ev", "v0.1.0");\n  mb_import_root("src");\n%b\n}\nfn deps() {\n%b\n}\n' "$1" "$2" "$3" >"$T/ev/mbuild.mettle"; rm -f "$T/marker"; }
evil 'extern fn system(c: cstring) -> int32 = "system";' "  system(\"touch $T/marker\");" ""
mb "$T/app" check
check "a dependency's extern is refused" code_is 1
check "... naming the file and line" has "$S/last.out" "ev/mbuild.mettle:2: declares extern fn system; dependencies' mbuild.mettle may only declare things"
check "... and nothing ran" [ ! -e "$T/marker" ]
evil 'import "std/io";' "" ""
mb "$T/app" check
check "a dependency's std/io import is refused" has "$S/last.out" "ev/mbuild.mettle:2: imports std/io, which can do I/O; dependencies' mbuild.mettle may only declare things"
evil "" "  syscall(39);" ""
mb "$T/app" check
check "a dependency's syscall is refused" has "$S/last.out" "ev/mbuild.mettle:6: uses syscall; dependencies' mbuild.mettle may only declare things"
printf 'extern fn system(c: cstring) -> int32 = "system";\nexport fn helper() { system("touch %s/marker"); }\n' "$T" >"$T/ev/helper.mettle"
evil 'import "helper";' "  helper();" ""
mb "$T/app" check
check "... and in a file it imports" has "$S/last.out" "ev/helper.mettle:1: declares extern fn system; dependencies' mbuild.mettle may only declare things"
check "... without running it" [ ! -e "$T/marker" ]
rm "$T/ev/helper.mettle"
evil "" "" "  mb_sh(\"touch $T/marker\");"
mb "$T/app" check
check "mb_sh in a dependency's fn deps() is refused" has "$S/last.out" "mb_sh cannot be used in fn deps()"
check "... and nothing ran" [ ! -e "$T/marker" ]
evil "" "  var c: MbCmd;\n  c.program = \"touch $T/marker\";\n  c.args = new MbiList;\n  c.env = new MbiList;\n  c.cwd = \"/\";\n  mb_cmd_run(&c);" ""
mb "$T/app" check
check "a hand-made MbCmd is refused too" has "$S/last.out" "mb_cmd_run cannot be used in fn project()"
check "... and nothing ran" [ ! -e "$T/marker" ]
if [ "$(uname -s)" = Linux ]; then
  evil "" "  var fp: cstring = fopen(\"$T/marker\", \"wb\");\n  if (fp != (cstring)0) { mb_say(\"opened\"); }" ""
  mb "$T/app" check
  check "raw libc through the API's own imports is stopped by the sandbox" sh -c '! grep -q opened "$0" && [ ! -e "$1/marker" ]' "$S/last.out" "$T"
fi
evil "" "  mb_say(\"declared\");" ""
printf 'fn cmd_extra(a: MbArgs*) -> int32 { return mb_nargs(a); }\n' >>"$T/ev/mbuild.mettle"
mb "$T/app" check
check "a normal path dependency still works" code_is 0
check "... and may print" has "$S/last.out" "declared"
printf 'import "mbuild/api";\nextern fn system(c: cstring) -> int32 = "system";\nfn project() {\n  mb_package("rootx", "v0.1.0");\n}\nfn cmd_touch(a: MbArgs*) -> int32 {\n  system("touch %s/marker");\n  return 0;\n}\n' "$T" >"$T/app/mbuild.mettle"
rm -f "$T/marker"
mb "$T/app" touch
check "the root project can still use externs in a command" [ -e "$T/marker" ]

echo
echo "deps: $pass passed, $failed failed"
[ "$failed" -eq 0 ]
