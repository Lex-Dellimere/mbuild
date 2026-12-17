#!/bin/sh
# registry.sh: sha256, the registry address mettle pkg gets, archive checks
# (tests/unit/registry_test.mettle), then registry init, publish, yank, search and info.
#   METTLE=dev-compiler sh tests/e2e/registry.sh
#   (scratch: $MBTEST_TMP; METTLE_WIN: also under wine)

set -u
here="$(cd "$(dirname "$0")/../.." && pwd)"
METTLE="${METTLE:-$here/../Mettle/bin/mettle}"
S="${MBTEST_TMP:-/tmp/mbuild-test-${USER:-user}/registry}"
rm -rf "$S"
mkdir -p "$S"
export WINEDEBUG=-all
export LC_ALL=C METTLE NO_COLOR=1
unset MBUILD_REGISTRY_CORP MBUILD_TAR METTLE_REGISTRY MBUILD_COLOR

pass=0
failed=0
ok() { pass=$((pass + 1)); echo "PASS $1"; }
bad() {
  failed=$((failed + 1))
  echo "FAIL $1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     | /' | head -40
}
check() { # name, command...
  name="$1"; shift
  if "$@"; then ok "$name"; else bad "$name" "$(cat "$S/last.out" 2>/dev/null)"; fi
}
has() { grep -qF -- "$1" "$S/last.out"; }
hasnt() { ! grep -qF -- "$1" "$S/last.out"; }
line() { grep -qx -- "$1" "$S/last.out"; }
code_is() { [ "$(cat "$S/last.code")" = "$1" ]; }
out_is() { [ "$(cat "$S/last.out")" = "$1" ]; }
# run ARGS...: the driver with stdout+stderr in last.out, exit code in last.code
run() { "$DRV" "$@" >"$S/last.out" 2>&1; echo $? >"$S/last.code"; }
sum() { sha256sum | cut -c1-64; }
# mbs ARGS...: mbuild (MBS) in the directory SW
mbs() { ( cd "$SW" && "$MBS" "$@" ) >"$S/last.out" 2>&1; echo $? >"$S/last.code"; }
# release NAME VERSION: the release line of NAME VERSION in the registry P
release() { awk -F'\t' -v v="$2" '$1 == "release" && $2 == v' "$P/v1/packages/$1.txt"; }
# indexed NAME VERSION: index.txt of P names NAME at VERSION
indexed() {
  grep -qx "$(printf 'package\t%s\t%s\t%s test package' "$1" "$2" "$1")" "$P/v1/index.txt"
}
# releases NAME: how many releases P has of NAME
releases() { grep -c "^release" "$P/v1/packages/$1.txt"; }
# packed ARCHIVE FILE: FILE from the tar ARCHIVE
packed() { tar -xOf "$1" "$2"; }

echo "== building the driver"
for mode in ${MBTEST_MODES:-debug release}; do
  flag=""; [ $mode = release ] && flag="--release"
  log="$S/build-$mode.log"
  sh "$here/tools/mcompile.sh" $flag "$here/tests/unit/registry_test.mettle" -o "$S/drv-$mode" \
    >"$log" 2>&1 || { cat "$log"; exit 1; }
  if [ "$(sh "$here/tools/warnings.sh" "$log")" != 0 ]; then
    bad "driver builds without warnings ($mode)" "$(cat "$log")"
  fi
  log="$S/build-mbuild-$mode.log"
  sh "$here/tools/mcompile.sh" $flag "$here/src/main.mettle" -o "$S/mbuild-$mode" >"$log" 2>&1 ||
    { cat "$log"; exit 1; }
done

echo "== fixtures"
F="$S/fx"
sh "$here/tests/fixtures/make-registry.sh" "$F" >/dev/null 2>&1 ||
  { echo "make-registry.sh failed"; exit 1; }
REG="$F/registry"
head -c 16777216 /dev/urandom >"$S/big.bin"
X="$S/tars"
mkdir -p "$X"
python3 - "$X" <<'EOF'
import io, sys, tarfile
d = sys.argv[1]
def mk(name, members):
    with tarfile.open(d + "/" + name + ".tar", "w", format=tarfile.GNU_FORMAT) as t:
        for kind, path, extra in members:
            ti = tarfile.TarInfo(path)
            if kind == "f":
                ti.size = 1
                t.addfile(ti, io.BytesIO(b"x"))
            else:
                ti.type = {"h": tarfile.LNKTYPE, "s": tarfile.SYMTYPE, "p": tarfile.FIFOTYPE}[kind]
                ti.linkname = extra or ""
                t.addfile(ti)
mk("hard", [("f", "a.mettle", None), ("h", "b.mettle", "../../outside")])
mk("symlink", [("f", "a.mettle", None), ("s", "passwd", "/etc/passwd")])
mk("dotdot", [("f", "../x", None)])
mk("abs", [("f", "/abs-out", None)])
mk("long", [("f", "a" * 300 + ".mettle", None)])
mk("fifo", [("p", "pipe", None)])
EOF

# pkgdir DIR NAME VERSION [DEPS-LINES]: a publishable package whose files sit under src
pkgdir() {
  rm -rf "$1"; mkdir -p "$1/src/sub"
  {
    printf 'import "mbuild/api";\n\nfn project() {\n  mb_package("%s", "%s");\n' "$2" "$3"
    printf '  mb_meta("description", "%s test package");\n  mb_meta("license", "MIT");\n' "$2"
    printf '  mb_import_root("src");\n}\n\nfn deps() {\n%s}\n' "${4:-}"
  } >"$1/mbuild.mettle"
  printf 'import "mbuild/init";\n\nfn options() {\n}\n\n' >"$1/init.rules"
  printf 'fn plan() {\n  mi_next("mbuild run");\n}\n' >>"$1/init.rules"
  echo MIT >"$1/LICENSE"
  printf 'x\n' >"$1/src/sub/data.txt"
}
# manifest LINES...: the corpapp manifest.toml, one argument per line
manifest() { printf '%s\n' "$@" >"$T/corpapp/manifest.toml"; }

suite() { # MODE
  mode="$1"
  DRV="$S/drv-$mode"
  MBS="$S/mbuild-$mode"
  T="$S/$mode"
  mkdir -p "$T/app"
  export MBUILD_HOME="$T/home" METTLE_CACHE="$T/cache"
  export MBUILD_REGISTRY="$REG"
  echo "== sha256 ($mode)"
  run sha-string ""; check "sha \"\" ($mode)" out_is "$(printf '' | sum)"
  run sha-string abc; check "sha abc ($mode)" out_is "$(printf abc | sum)"
  for n in 55 56 64 1000000; do
    run sha-repeat a $n
    check "sha of $n bytes ($mode)" out_is "$(head -c $n /dev/zero | tr '\0' a | sum)"
  done
  run sha-file "$S/big.bin"; check "sha_file 16 MB ($mode)" out_is "$(sum <"$S/big.bin")"
  run sha-file "$S/absent"; check "sha_file of a missing file is empty ($mode)" out_is "<none>"

  echo "== registry list ($mode)"
  run list "$T/app"; check "default from MBUILD_REGISTRY ($mode)" out_is "default $REG"
  mkdir -p "$T/corpapp"
  manifest '[package]' 'name = "corpapp"' '' '[registry.corp]' 'url = "../corp"'
  run list "$T/corpapp"
  check "declared registries come first ($mode)" \
    out_is "$(printf 'corp ../corp\ndefault %s' "$REG")"
  run dir "$T/corpapp" corp
  check "a relative path registry is against the root ($mode)" out_is "$T/corp"
  printf '[registry.corp]\nurl = "/local/corp"\n' >"$T/corpapp/local.toml"
  run list "$T/corpapp"
  check "mbuild.local.mettle overrides mbuild.mettle ($mode)" has "corp /local/corp"
  MBUILD_REGISTRY_CORP="file:///env/corp" run list "$T/corpapp"
  check "MBUILD_REGISTRY_CORP overrides both ($mode)" has "corp file:///env/corp"
  MBUILD_REGISTRY_CORP="file:///env/corp" run dir "$T/corpapp" corp
  check "reg_dir_of file:// ($mode)" out_is "/env/corp"
  MBUILD_REGISTRY_CORP="https://x.invalid/r" run dir "$T/corpapp" corp
  check "reg_dir_of https is empty ($mode)" out_is "<none>"
  rm "$T/corpapp/local.toml"
  MBUILD_REGISTRY= run list "$T/app"
  check "with no MBUILD_REGISTRY the default has no url ($mode)" out_is "default <none>"

  echo "== the address mettle pkg gets ($mode)"
  run address "$T/app"; check "a registry directory gets /v1 ($mode)" out_is "$REG/v1"
  MBUILD_REGISTRY="$REG/v1" run address "$T/app"
  check "a directory holding index.txt is taken as is ($mode)" out_is "$REG/v1"
  MBUILD_REGISTRY="file://$REG" run address "$T/app"
  check "file:// is a directory ($mode)" out_is "$REG/v1"
  MBUILD_REGISTRY="https://r.example/reg/" run address "$T/app"
  check "an https URL gets /v1 ($mode)" out_is "https://r.example/reg/v1"
  MBUILD_REGISTRY="https://r.example/reg/v1/" run address "$T/app"
  check "an https URL ending in /v1 is kept ($mode)" out_is "https://r.example/reg/v1"
  MBUILD_REGISTRY= run address "$T/app"
  check "with none set, mettle pkg keeps its own ($mode)" out_is "<none>"
  manifest '[package]' 'name = "corpapp"' '' '[dependencies]' \
    'x = { version = "1.0.0", registry = "corp" }' '' '[registry.corp]' 'url = "../corp"'
  run address "$T/corpapp"; check "mb_dep_from picks its registry ($mode)" out_is "$T/corp/v1"
  MBUILD_REGISTRY_CORP="https://c.example" run address "$T/corpapp"
  check "MBUILD_REGISTRY_CORP names its address ($mode)" out_is "https://c.example/v1"
  printf '[registry.corp]\nurl = "/local/corp"\n' >"$T/corpapp/local.toml"
  run address "$T/corpapp"
  check "mbuild.local.mettle names its address ($mode)" out_is "/local/corp/v1"
  rm "$T/corpapp/local.toml"
  run named "$T/corpapp" corp; check "reg_address_named ($mode)" out_is "$T/corp/v1"
  run named "$T/corpapp" nope
  check "reg_address_named of an unknown registry ($mode)" eval 'code_is 1 &&
    has "unknown registry nope"'
  manifest '[package]' 'name = "two"' '' '[dependencies]' \
    'x = { version = "1.0.0", registry = "corp" }' 'y = { version = "1.0.0", registry = "other" }' \
    '' '[registry.corp]' 'url = "../corp"' '' '[registry.other]' 'url = "../other"'
  run address "$T/corpapp"
  check "packages from two registries are refused ($mode)" eval 'code_is 1 &&
    has "error: mbuild.mettle takes packages from registries corp and other" &&
    has ", and mettle pkg reads one" && has "help: take every package from one registry"'
  manifest '[package]' 'name = "ghost"' '' '[dependencies]' \
    'x = { version = "1.0.0", registry = "ghost" }'
  run address "$T/corpapp"
  check "a registry with no url ($mode)" eval 'code_is 1 && has "error: registry ghost has no url"'

  echo "== archive checks ($mode)"
  run check "$REG/v1/archives/strutil-1.0.0.tar"
  check "an archive from mettle pkg pack passes ($mode)" eval 'code_is 0 && out_is ok'
  for t in symlink hard fifo; do
    run check "$X/$t.tar"
    check "a $t member is refused ($mode)" eval 'code_is 1 &&
      has "is not a regular file or directory; refusing to extract it"'
  done
  run check "$X/dotdot.tar"
  check "a ../ member is refused ($mode)" eval 'code_is 1 &&
    has "member \`../x\` leaves the package directory"'
  run check "$X/abs.tar"
  check "an absolute member is refused ($mode)" eval 'code_is 1 &&
    has "member \`/abs-out\` is an absolute path"'
  run check "$X/long.tar"
  check "an over-long name is refused ($mode)" eval 'code_is 1 && has "has an over-long name"'

  echo "== registry init ($mode)"
  P="$T/pub"
  SW="$T/pubwork"
  mkdir -p "$SW"
  export MBUILD_REGISTRY="$P"
  mbs registry init "$P"
  check "registry init ($mode)" eval 'code_is 0 &&
    [ "$(cat "$P/v1/index.txt")" = mettle-registry-1 ] &&
    [ -d "$P/v1/packages" ] && [ -d "$P/v1/archives" ]'
  mbs registry init "$P"; check "init twice ($mode)" eval 'code_is 1 && has "is already a registry"'
  mbs registry init
  check "registry init needs DIR ($mode)" eval 'code_is 1 &&
    has "mbuild registry takes \`init DIR\`"'

  echo "== publish ($mode)"
  pkgdir "$T/pa" pa 1.0.0
  printf 'export fn pa_val() -> int32 {\n  return 7;\n}\n' >"$T/pa/src/pa.mettle"
  SW="$T/pa"
  mbs publish --to "$P" --dry-run
  check "dry run lists, writes nothing ($mode)" eval 'code_is 0 && has "  src/sub/data.txt" &&
    has "name = pa" && has "license = MIT" && [ ! -f "$P/v1/packages/pa.txt" ]'
  mbs publish --to "$P"
  a="$P/v1/archives/pa-1.0.0.tar"
  check "publish ($mode)" eval 'code_is 0 && has "Published pa v1.0.0 to $P" && [ -f "$a" ]'
  want=$(printf 'release\t1.0.0\t%s\t%s\t-\tlive\t-' "$(sum <"$a")" "$(wc -c <"$a" | tr -d ' ')")
  check "the release line names the archive's sha256 and size ($mode)" \
    [ "$(release pa 1.0.0)" = "$want" ]
  want=$(printf 'mettle-registry-1\nname\tpa\ndescription\tpa test package')
  check "the package file's header ($mode)" [ "$(head -3 "$P/v1/packages/pa.txt")" = "$want" ]
  want=$(printf 'mettle-registry-1\npackage\tpa\t1.0.0\tpa test package')
  check "index.txt names the newest release ($mode)" [ "$(cat "$P/v1/index.txt")" = "$want" ]
  want="LICENSE init.rules mbuild.mettle mettle.package pa.mettle sub/data.txt "
  check "the import root's files sit at the package root ($mode)" \
    [ "$(tar -tf "$a" | tr '\n' ' ')" = "$want" ]
  check "the published mbuild.mettle has no import root ($mode)" \
    sh -c '! tar -xOf "$0" mbuild.mettle | grep -q mb_import_root' "$a"
  check "the archive holds mettle.package ($mode)" eval 'packed "$a" mettle.package |
    grep -qx "version = 1.0.0" &&
    packed "$a" mettle.package | grep -qx "description = pa test package"'
  mbs publish --to "$P"
  check "the same version twice ($mode)" eval 'code_is 1 && has "pa v1.0.0 is already in"'
  mbs publish --to "$T/nowhere"
  check "publish into a non-registry ($mode)" eval 'code_is 1 &&
    has "is not a registry (no v1/index.txt)"'
  sed -i 's/"1.0.0"/"1.1.0"/' "$T/pa/mbuild.mettle"
  sed -i '/mb_meta("license"/d' "$T/pa/mbuild.mettle"
  mbs publish --to "$P"
  check "publish needs a license ($mode)" eval 'code_is 1 &&
    has "a published package needs a description and a license"'
  sed -i 's/mb_package("pa", "1.1.0");/&\n  mb_meta("license", "MIT");/' "$T/pa/mbuild.mettle"
  printf 'export fn pa_other() -> int32 {\n  return 8;\n}\n' >"$T/pa/src/pa.mettle"
  mbs publish --to "$P"
  check "a break inside a line is refused, against the version mettle pkg installs ($mode)" \
    eval 'code_is 1 && has "pa v1.1.0 breaks the API of v1.0.0" && [ "$(releases pa)" = 1 ]'
  printf 'export fn pa_val() -> int32 {\n  return 7;\n}\n\n' >"$T/pa/src/pa.mettle"
  printf 'export fn pa_other() -> int32 {\n  return 8;\n}\n' >>"$T/pa/src/pa.mettle"
  mbs publish --to "$P"
  check "a second version ($mode)" eval 'code_is 0 && [ "$(releases pa)" = 2 ] && indexed pa 1.1.0'
  pkgdir "$T/pk" pk 1.0.0 '  mb_dep("pa", "1.0.0");
'
  printf 'import "pa/pa";\n\nexport fn pk_val() -> int32 {\n  return pa_val() + 1;\n}\n' \
    >"$T/pk/src/pk.mettle"
  SW="$T/pk"
  mbs publish --to "$P"
  check "a requirement goes in the release line and mettle.package ($mode)" eval 'code_is 0 &&
    release pk 1.0.0 | grep -q "	live	pa@1.0.0$" &&
    packed "$P/v1/archives/pk-1.0.0.tar" mettle.package | grep -qx "require = pa 1.0.0"'
  run versions "$P" pa; check "reg_versions ($mode)" out_is "$(printf 'v1.0.0\nv1.1.0')"

  echo "== install what was published ($mode)"
  mkdir -p "$T/use/src"
  {
    printf 'import "mbuild/api";\n\nfn project() {\n  mb_package("use", "0.1.0");\n}\n\n'
    printf 'fn deps() {\n  mb_dep("pk", "1.0.0");\n}\n'
  } >"$T/use/mbuild.mettle"
  printf 'import "std/io";\nimport "pk/pk";\n\n' >"$T/use/src/main.mettle"
  printf 'fn main() -> int32 {\n  println("pk={pk_val()}");\n  return 0;\n}\n' \
    >>"$T/use/src/main.mettle"
  SW="$T/use"
  mbs run
  check "a project builds from the published registry ($mode)" eval 'code_is 0 && line "pk=8" &&
    has "Installed pa 1.0.0" && has "Installed pk 1.0.0"'
  want=$(printf 'package\tpk\t1.0.0\t%s' "$(sum <"$P/v1/archives/pk-1.0.0.tar")")
  check "mettle.lock holds the published sha256 ($mode)" grep -qx "$want" "$T/use/mettle.lock"

  echo "== yank ($mode)"
  SW="$T/pubwork"
  mbs yank pa@v1.1.0 --to "$P"
  check "yank ($mode)" eval 'code_is 0 && has "Yanked pa v1.1.0" &&
    release pa 1.1.0 | grep -q "	yanked	-$" && release pa 1.0.0 | grep -q "	live	-$"'
  check "index.txt falls back to the newest live release ($mode)" indexed pa 1.0.0
  mbs info pa
  check "info marks the yanked version ($mode)" eval 'code_is 0 && line "pa 1.0.0" &&
    has "  Versions:      1.1.0 (yanked), 1.0.0"'
  mbs yank pa@1.1.0 --to "$P" --undo
  check "yank --undo ($mode)" eval 'code_is 0 && has "Unyanked pa v1.1.0" &&
    release pa 1.1.0 | grep -q "	live	-$" && indexed pa 1.1.0'
  mbs yank pa@3.0.0 --to "$P"
  check "yank of an absent version ($mode)" eval 'code_is 1 && has "has no pa 3.0.0"'
  mbs yank nope@1.0.0 --to "$P"
  check "yank of an absent package ($mode)" eval 'code_is 1 && has "has no package named nope"'
  mbs yank pa --to "$P"
  check "yank takes NAME@VERSION ($mode)" eval 'code_is 1 && has "mbuild yank takes NAME@VERSION"'
  mbs yank pa@1.0.0 --to "$T/nowhere"
  check "yank in a non-registry ($mode)" eval 'code_is 1 && has "is not a registry"'
  export MBUILD_REGISTRY="$REG"

  echo "== search and info ($mode)"
  SW="$T/search-cwd"
  mkdir -p "$SW"
  export MBUILD_HOME="$T/home-search"
  mbs search
  check "search lists every package ($mode)" eval 'code_is 0 &&
    grep -q "^textfmt  *0.1.0  *text formatting$" "$S/last.out" &&
    grep -q "^yanky  *1.0.0 " "$S/last.out" && [ "$(grep -c . "$S/last.out")" -gt 10 ]'
  mbs search vecm
  check "search by name ($mode)" eval 'code_is 0 && has "vecmath" && hasnt "strutil"'
  mbs search FORMATTING
  check "search by description, any case ($mode)" eval 'code_is 0 && has "textfmt" &&
    hasnt "strutil"'
  mbs info textfmt
  check "info: description, registry, requirements, functions ($mode)" eval 'code_is 0 &&
    line "textfmt 0.1.0" && has "  text formatting" && has "  License:       MIT" &&
    has "  Registry:      $REG/v1" && has "  Requires:      strutil 1.1.0" &&
    has "    textfmt.mettle" && has "      fn tf_banner(s: string) -> string"'
  i="$MBUILD_HOME/info/textfmt-0.1.0"
  check "info installs through mettle pkg under MBUILD_HOME ($mode)" eval '
    [ -f "$i/mettle.lock" ] &&
    [ -f "$i/.mettle/packages/textfmt-0.1.0/textfmt.mettle" ]'
  check "info writes nothing where it runs ($mode)" [ -z "$(ls -A "$SW")" ]
  mbs info strutil
  check "info takes the newest version ($mode)" eval 'line "strutil 1.1.0" &&
    has "  Versions:      1.1.0, 1.0.0"'
  mbs info strutil@1.0.0; check "info PKG@VERSION ($mode)" line "strutil 1.0.0"
  mbs info strutil@v1; check "info PKG@v1 is the newest in the line ($mode)" line "strutil 1.1.0"
  mbs info yanky
  check "info: yanked versions are marked ($mode)" eval 'line "yanky 1.0.0" &&
    has "  Versions:      1.0.1 (yanked), 1.0.0"'
  mbs info yanky@1.0.1; check "info of a yanked version ($mode)" line "yanky 1.0.1 (yanked)"
  mbs info strutl
  check "info of an unknown name ($mode)" eval 'code_is 1 &&
    has "error: the registry has no package named strutl" &&
    has "help: look for it with \`mbuild search strutl\`"'
  mbs info strutil@7
  check "info of a version that is not there ($mode)" eval 'code_is 1 &&
    has "the registry has no version of strutil that 7 names (it has 1.1.0, 1.0.0)"'
  mbs info badsum
  check "info shows the checksum error of mettle pkg ($mode)" eval 'code_is 1 &&
    has "badsum-1.0.0: downloaded sha256" && has "expected 9f8e7d6c5b4a3921"'
  mbs info strutil --readme
  check "info --readme of a package with none lists its functions ($mode)" eval 'code_is 0 &&
    has "strutil has no README; its exported functions:" &&
    has "      fn su_shout(s: string) -> string"'
  mbs __complete packages text
  check "__complete packages with a prefix ($mode)" eval 'code_is 0 && out_is textfmt'
  export MBUILD_HOME="$T/home"
}

suite debug
case " ${MBTEST_MODES:-debug release} " in *" release "*) suite release ;; esac

if [ -n "${METTLE_WIN:-}" ]; then
  echo "== wine"
  log="$S/build-win.log"
  "$METTLE_WIN" --build "$here/tests/unit/registry_test.mettle" -o "$S/drv.exe" >"$log" 2>&1 ||
    bad "Windows driver builds" "$(cat "$log")"
  DRV="wine"
  run "$S/drv.exe" sha-string abc; check "wine: sha abc" has "$(printf abc | sum)"
else
  echo "note: METTLE_WIN not set; wine tests skipped"
fi

echo
echo "registry: $pass passed, $failed failed"
[ $failed -eq 0 ]
