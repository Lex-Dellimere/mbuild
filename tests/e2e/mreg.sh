#!/bin/sh
# mreg.sh: a registry in the compiler's format through a path and http, end to end with a real
# mbuild and mettle pkg: install, lock, build, run, then search, info and __complete packages.
#   METTLE=dev-compiler sh tests/e2e/mreg.sh   (scratch: $MBTEST_TMP)

set -u
here="$(cd "$(dirname "$0")/../.." && pwd)"
METTLE="${METTLE:-$here/../Mettle/bin/mettle}"
S="${MBTEST_TMP:-/tmp/mbuild-test-${USER:-me}/mreg}"
rm -rf "$S"
mkdir -p "$S"
export LC_ALL=C NO_COLOR=1 METTLE
unset MBUILD_COLOR MBUILD_TAR METTLE_REGISTRY

pass=0
failed=0
ok() { pass=$((pass + 1)); echo "PASS $1"; }
bad() {
  failed=$((failed + 1))
  echo "FAIL $1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     | /' | head -30
}
check() {
  name="$1"; shift
  if "$@"; then ok "$name"; else bad "$name" "$(cat "$S/last.out" 2>/dev/null)"; fi
}
has() { grep -qF -- "$1" "$S/last.out"; }
hasnt() { ! grep -qF -- "$1" "$S/last.out"; }
line() { grep -qx -- "$1" "$S/last.out"; }
code_is() { [ "$(cat "$S/last.code")" = "$1" ]; }
out_is() { [ "$(cat "$S/last.out")" = "$1" ]; }
mb() { "$MB" "$@" >"$S/last.out" 2>&1; echo $? >"$S/last.code"; }

echo "== mbuild and the fixture"
sh "$here/tools/mcompile.sh" "$here/src/main.mettle" -o "$S/mbuild" >"$S/build.log" 2>&1 ||
  { cat "$S/build.log"; exit 1; }
MB="$S/mbuild"
sh "$here/tests/fixtures/make-mettle-registry.sh" "$S/fx" >/dev/null || exit 1
REG="$S/fx/mreg"
sha() { sha256sum "$REG/v1/archives/$1" | cut -c1-64; }

pid=""
trap 'kill $pid 2>/dev/null' EXIT
H=""
if command -v python3 >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
  port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])')
  (cd "$REG" && exec python3 -m http.server "$port" --bind 127.0.0.1 >"$S/http.log" 2>&1) &
  pid=$!
  i=0
  while [ $i -lt 50 ] && ! curl -fs "http://127.0.0.1:$port/v1/index.txt" >/dev/null 2>&1; do
    sleep 0.1; i=$((i + 1))
  done
  H="http://127.0.0.1:$port/"
else
  echo "note: http registry skipped (no python3 or curl)"
fi

# app DIR DEPS MAIN: a project with the mb_dep lines DEPS and src/main.mettle MAIN
app() {
  rm -rf "$1"; mkdir -p "$1/src"
  {
    printf 'import "mbuild/api";\n\nfn project() {\n'
    printf '  mb_package("%s", "0.1.0");\n}\n\n' "$(basename "$1")"
    printf 'fn deps() {\n%s}\n' "$2"
  } >"$1/mbuild.mettle"
  printf '%s\n' "$3" >"$1/src/main.mettle"
}
MAIN='import "std/io";
import "greet/greet";
import "textkit/extra";

fn main() -> int32 {
  println(gr_hello("bob"));
  println(tk_twice(tk_version()));
  return 0;
}'
DEPS='  mb_dep("greet", "1.0.0");
  mb_dep("textkit", "1.1.0");
'

for form in path http; do
  if [ $form = path ]; then URL="$REG"; else URL="$H"; [ -n "$URL" ] || continue; fi
  echo "== $form"
  export MBUILD_HOME="$S/home-$form" METTLE_CACHE="$S/cache-$form" MBUILD_REGISTRY="$URL"
  W="$S/$form"
  app "$W/app" "$DEPS" "$MAIN"
  cd "$W/app" || exit 1
  mb run -v
  check "run ($form)" eval 'code_is 0 && line "hello bob!" && line "textkit 1.1.0textkit 1.1.0"'
  check "mettle pkg gets the registry's v1 address ($form)" has "> METTLE_REGISTRY=${URL%/}/v1 "
  check "mettle pkg picks textkit 1.1.0 over greet's 1.0.0 ($form)" eval '
    has "Installed greet 1.0.0" && has "Installed textkit 1.1.0" && hasnt "textkit 1.0.0"'
  want=$(printf 'require = greet 1.0.0\nrequire = textkit 1.1.0')
  check "mettle.package holds the requirements ($form)" \
    [ "$(grep '^require' mettle.package)" = "$want" ]
  want=$(printf 'package\tgreet\t1.0.0\t%s\npackage\ttextkit\t1.1.0\t%s' \
    "$(sha greet-1.0.0.tar)" "$(sha textkit-1.1.0.tar)")
  check "mettle.lock holds the archives' sha256 ($form)" \
    [ "$(grep '^package' mettle.lock)" = "$want" ]
  check "installed under .mettle/packages, linked from .mbuild/deps ($form)" sh -c '
    [ "$(readlink .mbuild/deps/greet)" = "$PWD/.mettle/packages/greet-1.0.0" ] &&
    [ -f .mbuild/deps/greet/mettle.package ] && [ -f .mbuild/deps/greet/greet.mettle ]'
  mb build
  check "a second build installs nothing ($form)" eval 'code_is 0 && hasnt "Installed"'
  mb deps
  check "deps lists the registry packages ($form)" eval 'code_is 0 &&
    has "greet v1.0.0 (registry)" && has "textkit v1.1.0 (registry)"'

  app "$W/badapp" '  mb_dep("badsha", "1.0.0");
' 'import "badsha/badsha";
fn main() -> int32 {
  return bs_x() - 1;
}'
  cd "$W/badapp" || exit 1
  mb build
  check "a wrong sha256 is the error of mettle pkg ($form)" eval 'code_is 1 &&
    has "error: mettle pkg install: badsha-1.0.0: downloaded sha256" &&
    has "expected 0000000000000000000000000000000000000000000000000000000000000000"'
  check "a wrong sha256 leaves nothing installed ($form)" \
    eval '[ ! -e .mbuild/deps/badsha ] && [ ! -e .mettle/packages/badsha-1.0.0 ]'

  app "$W/oldapp" '  mb_dep("old", "1.0.0");
' 'import "old/old";
fn main() -> int32 {
  return old_x() - 1;
}'
  cd "$W/oldapp" || exit 1
  mb build
  check "a required yanked version installs with a warning ($form)" eval 'code_is 0 &&
    has "warning: old 1.0.0 is yanked" && hasnt "note: warning" && has "Installed old 1.0.0"'
done

echo "== an inherited METTLE_REGISTRY"
export MBUILD_HOME="$S/home-env" METTLE_CACHE="$S/cache-env"
app "$S/envapp" "$DEPS" "$MAIN"
cd "$S/envapp" || exit 1
env -u MBUILD_REGISTRY METTLE_REGISTRY="$REG/v1" "$MB" run -v >"$S/last.out" 2>&1
echo $? >"$S/last.code"
check "with no MBUILD_REGISTRY, mettle pkg reads METTLE_REGISTRY" eval 'code_is 0 &&
  line "hello bob!" && hasnt "> METTLE_REGISTRY="'
cd "$S" || exit 1

case " ${MBTEST_MODES:-debug release} " in *" release "*)
  log="$S/build-release.log"
  sh "$here/tools/mcompile.sh" --release "$here/src/main.mettle" -o "$S/mbuild-release" \
    >"$log" 2>&1 ||
    { cat "$log"; exit 1; } ;;
esac
search_suite() { # MODE
  mode="$1"
  if [ $mode = debug ]; then MB="$S/mbuild"; else MB="$S/mbuild-release"; fi
  echo "== mbuild search ($mode)"
  export MBUILD_HOME="$S/home-search-$mode" METTLE_CACHE="$S/cache-search-$mode"
  export MBUILD_REGISTRY="$REG"
  W="$S/search-$mode"
  rm -rf "$W"; mkdir -p "$W/plain"
  cd "$W/plain" || exit 1
  mb search
  check "search lists every package, outside a project ($mode)" eval 'code_is 0 &&
    [ "$(awk "!/Created/ {print \$1}" "$S/last.out" | tr "\n" " ")" = \
      "badsha greet old textkit " ] &&
    grep -q "^textkit  *1.1.0  *textkit test package$" "$S/last.out"'
  check "search writes nothing where it runs ($mode)" [ -z "$(ls -A "$W/plain")" ]
  mb search greet
  check "search by name ($mode)" eval 'code_is 0 && has "greet" && hasnt "textkit"'
  mb search GREET
  check "search ignores case ($mode)" eval 'code_is 0 && has "greet" && hasnt "textkit"'
  mb search "textkit test"
  check "search by description ($mode)" eval 'code_is 0 && has "textkit" && hasnt "greet"'
  mb search zzz
  check "search with no match says so ($mode)" eval 'code_is 0 &&
    out_is "no package matches \`zzz\`"'
  if [ -n "$H" ]; then
    MBUILD_REGISTRY="$H" mb search tk
    check "search through http ($mode)" eval 'code_is 0 && has "textkit" && hasnt "greet"'
  fi
  cd "$S" || exit 1
}

info_suite() { # MODE
  mode="$1"
  if [ $mode = debug ]; then MB="$S/mbuild"; else MB="$S/mbuild-release"; fi
  echo "== mbuild info ($mode)"
  export MBUILD_HOME="$S/home-info-$mode" METTLE_CACHE="$S/cache-info-$mode"
  export MBUILD_REGISTRY="$REG"
  W="$S/info-$mode"
  rm -rf "$W"; mkdir -p "$W/plain"
  cd "$W/plain" || exit 1
  mb info textkit
  check "info: the newest version first ($mode)" eval 'code_is 0 && line "textkit 1.1.0"'
  check "info: the details ($mode)" eval 'has "  textkit test package" &&
    has "  License:       MIT" && has "  Source:        https://example.com/textkit" &&
    has "  Registry:      $REG/v1" && has "  Versions:      1.1.0, 1.0.0" && hasnt "Requires"'
  check "info: the README intro, up to the first heading ($mode)" eval '
    has "  Small text helpers: shout, twice." && has "  No allocation." && hasnt "## Use" &&
    hasnt "import \"textkit"'
  want=$(printf '%s\n' "    textkit.mettle" "      // Appends a bang to s." \
    "      // Keeps the case." "      fn tk_shout(s: string) -> string" "" \
    "      /// The version of this textkit." "      fn tk_version() -> string")
  check "info: functions by file, doc comments above them ($mode)" \
    [ "$(sed -n '/^    textkit.mettle/,$p' "$S/last.out")" = "$want" ]
  check "info: a comment a blank line away is no doc ($mode)" eval 'has "    extra.mettle" &&
    has "      fn tk_twice(s: string) -> string" && hasnt "blank line away"'
  check "info writes nothing where it runs ($mode)" [ -z "$(ls -A "$W/plain")" ]
  mb info textkit@1.0.0
  check "info PKG@VERSION ($mode)" eval 'line "textkit 1.0.0" &&
    has "  Versions:      1.1.0, 1.0.0" && hasnt "Small text helpers"'
  mb info textkit@v1.0.0; check "info PKG@vVERSION ($mode)" line "textkit 1.0.0"
  mb info textkit@1; check "info PKG@LINE is the newest in the line ($mode)" line "textkit 1.1.0"
  mb info textkit@9
  check "info of a version that is not there ($mode)" eval 'code_is 1 &&
    has "error: the registry has no version of textkit that 9 names (it has 1.1.0, 1.0.0)"'
  mb info greet
  check "info: the requirements of a package with no mbuild.mettle ($mode)" eval 'code_is 0 &&
    has "  Requires:      textkit 1.0.0" && has "      fn gr_hello(name: string) -> string"'
  check "info of a package with no README still lists its functions ($mode)" eval '
    has "    greet.mettle" && hasnt "README"'
  mb info old
  check "info: a package whose versions are all yanked ($mode)" eval 'code_is 0 &&
    line "old 1.0.0 (yanked)" && has "  Versions:      1.0.0 (yanked)"'
  mb info gret
  check "info of an unknown name ($mode)" eval 'code_is 1 &&
    has "error: the registry has no package named gret" &&
    has "help: look for it with \`mbuild search gret\`"'
  mb info badsha
  check "info shows the checksum error of mettle pkg ($mode)" eval 'code_is 1 &&
    has "error: badsha-1.0.0: downloaded sha256"'
  mb info
  check "info takes a package ($mode)" eval 'code_is 1 && has "mbuild info takes one PKG[@VERSION]"'
  mb info textkit --readme
  check "info --readme prints the README as is ($mode)" \
    cmp -s "$S/last.out" "$S/fx/msrc/textkit-1.1.0/README.md"
  mb info greet --readme
  check "info --readme of a package with none lists its functions ($mode)" eval 'code_is 0 &&
    has "greet has no README; its exported functions:" &&
    has "      fn gr_hello(name: string) -> string"'

  echo "== mbuild __complete packages ($mode)"
  mb __complete packages
  check "__complete packages lists the registry ($mode)" \
    eval 'code_is 0 && [ "$(tr "\n" " " <"$S/last.out")" = "badsha greet old textkit " ]'
  mb __complete packages g
  check "__complete packages takes a prefix ($mode)" eval 'code_is 0 && out_is greet'
  MBUILD_REGISTRY="http://127.0.0.1:9/" mb __complete packages
  check "__complete packages is quiet when the registry fails ($mode)" eval 'code_is 0 &&
    [ ! -s "$S/last.out" ]'
  cd "$S" || exit 1
}
search_suite debug
info_suite debug
case " ${MBTEST_MODES:-debug release} " in *" release "*)
  search_suite release
  info_suite release ;;
esac
if [ -n "$H" ]; then
  MB="$S/mbuild"
  export MBUILD_HOME="$S/home-info-http" METTLE_CACHE="$S/cache-info-http" MBUILD_REGISTRY="$H"
  mkdir -p "$S/info-http"; cd "$S/info-http" || exit 1
  mb info textkit
  check "info through http" eval 'code_is 0 && line "textkit 1.1.0" &&
    has "  Registry:      ${H}v1" && has "      fn tk_twice(s: string) -> string"'
  cd "$S" || exit 1
fi
MB="$S/mbuild"

echo "== bare package imports (import \"greet\";)"
mkdir -p "$S/probe/p/greetp"
printf 'export fn gp() -> int32 {\n  return 0;\n}\n' >"$S/probe/p/greetp/greetp.mettle"
printf 'import "greetp";\nfn main() -> int32 {\n  return gp();\n}\n' >"$S/probe/main.mettle"
printf 'greetp=p/greetp\n' >"$S/probe/mettle.deps"
if (cd "$S/probe" && "$METTLE" --build main.mettle -o m >/dev/null 2>&1); then
  export MBUILD_HOME="$S/home-path" METTLE_CACHE="$S/cache-path" MBUILD_REGISTRY="$REG"
  app "$S/bare" "$DEPS" 'import "std/io";
import "greet";
import "textkit";

fn main() -> int32 {
  println(gr_hello(tk_version()));
  return 0;
}'
  cd "$S/bare" || exit 1
  mb run
  check "bare imports load the package's main module" eval 'code_is 0 && has "hello textkit 1.1.0!"'
else
  echo "note: bare package imports skipped (the compiler predates them)"
fi
cd "$S" || exit 1

echo "$pass passed, $failed failed"
[ $failed = 0 ]
