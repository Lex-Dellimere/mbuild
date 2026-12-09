# dependencies

packages come from registries: static folders that any web host, file
share or local directory can serve. local packages can also be used straight
from a directory.

## importing a package

a package import is the package name, then a file inside it:

```mettle
import "strutil/strutil";      // strutil.mettle at the package root
import "webfw/http/server";    // http/server.mettle
```

an import with a single component (`import "logger"`) is never a package:
it's a file next to yours, or a [component](components.md).

### import roots

a package that keeps its code in `src/` says so with
`mb_import_root("src")`, and `import "mistplot/core/scale"` then means
`src/core/scale.mettle`, for its users and for its own files. it holds for
path and registry packages alike. the directory must exist inside the
package:

```text
$ mbuild check
error: mbuild.mettle:5: mb_import_root("lib"): lib is not a directory
```

### adding a dependency by importing it

when an import's first component isn't a dependency yet, mbuild looks the
name up in the registries, adds the newest stable version to `mbuild.mettle`,
and builds:

```text
$ mbuild run
      Adding strutil v1.1.0 (registry default)
      Adding mbuild.mettle: mb_dep("strutil", "v1.1.0")
   Resolving dependencies
    Fetching strutil v1.1.0 (default)
     Updated AGENT.rules
   Compiling hello (linux, debug)
    Finished in 0.0s
     Running build/linux/debug/hello
hi!
```

a name no registry has is left to the compiler's error. `--locked` refuses
to add anything.

## declaring dependencies

in `fn deps()` of `mbuild.mettle`:

```mettle
fn deps() {
  mb_dep("strutil", "v1.1.0");               // from the registries
  mb_dep_from("corp", "auth", "v2.0.0");     // from one named registry
  mb_dep_path("widgets", "../widgets");      // a local directory with its own mbuild.mettle
}
```

| version | means |
|---|---|
| `"v1.2.0"` | 1.2.0 or higher, by minimal version selection (below) |
| `"v1.2"`, `"v1"` | the newest matching version |
| `"latest"` | the newest stable version, pinned in the lock on first use |

branches and commits don't exist here:

```text
$ mbuild get strutil@main
error: strutil@main: registry packages have versions only (v1.2.0, v1, latest)
```

a path package's `mbuild.mettle` is read for its dependencies, C code and
components; its commands, hooks, profiles and registries are ignored. a
directory with no `mbuild.mettle` works too, as plain source: no
dependencies, no C code, no bins. the name you give must match the
package's `mb_package` name; the directory name doesn't matter. an absolute
path stays absolute in `mettle.deps`.

the `-I` directories in a package's `mb_flags` reach every project that
depends on it. mbuild passes them to the compiler and writes a line for each
folder in them into the project's `mettle.deps`, so the project's own
`import "port/net"` resolves for plain `mettle` and for editors. a folder of
the same name at the project's root or import root keeps the name. the
package's own `mettle.deps` gets no such line, because it would beat the
`-I` the package passes for each target. alph picks its platform port with
`mb_flags("-I,ports/host")`.

a dependency's `mbuild.mettle` may only declare things: mbuild refuses `extern`, `syscall`, `asm` and any import but `mbuild/api` and stdlib modules without I/O (naming the file and line), and on linux runs it under the seccomp filter of `init.rules`; your own project's is not restricted.

## minimal version selection

each package's manifest lists its own dependencies. mbuild walks them from
your project and picks, for each package, the highest version anyone asked
for, never something newer. here `vecmath v0.2.0` needs `strutil v1.1.0` and
the project asks for `v1.0.0`:

```text
$ mbuild deps --tree
   Resolving dependencies
      Adding strutil v1.1.0 (registry default)
      Adding vecmath v0.2.0 (registry default)
    Fetching vecmath v0.2.0 (default)
mvs 0.1.0
|-- vecmath v0.2.0 (default) [native: C; c libs: m]
|   `-- strutil v1.1.0 (default)
`-- strutil v1.1.0 (default) (requires v1.0.0)
```

`mbuild why NAME` says how a version got picked:

```text
$ mbuild why strutil
strutil v1.1.0 (selected: the highest of the versions required)
  required by:
    mbuild.mettle requires v1.0.0
    mbuild.mettle -> textfmt v0.1.0 requires v1.1.0
  imported by:
    src/main.mettle:2
    textfmt v0.1.0: textfmt.mettle:1
```

a program holds one version of a package. versions in different
compatibility lines (`v1.x` and `v2.x`, or `v0.1.x` and `v0.2.x`) can't be
reconciled, and mbuild says what would fix it:

```text
$ mbuild build
   Resolving dependencies
error: apilib is required at incompatible versions:
    v1.0.0 (line v1) by mbuild.mettle -> old v1.0.0
    v2.0.0 (line v2) by mbuild.mettle -> new2 v1.0.0
  a program holds one version of a package: two lines would declare the same exported names twice
  help: old v1.1.0 requires apilib v2.0.0: run `mbuild get old@v1.1.0`
  help: or choose one version for the whole build in mbuild.mettle (you take responsibility for the others):
          mb_replace_version("apilib", "v2.0.0");
```

`mb_replace_version(name, version)` and `mb_replace_path(name, dir)` in
`fn deps()` override what everyone asks for. only your project's
replacements count. for a local checkout you're working on, put
`mb_replace_path` in `mbuild.local.mettle` instead
([project](project.md#mbuildlocalmettle)), so it never reaches the lock.

## the lock

```text
# mbuild.lock: generated by mbuild. Commit it.
# format 3
# requirements 637a62ca58776977c2694bb57a2dcc0a
greet v0.1.0 mine sha256:c64fc9e6735d8f0e392872c8e689109fd568d990be92830f21fbb44a31b1f8ce
strutil v1.1.0 default sha256:b825cfc54e55df0c00b962c79a59339607e0eb6e725980d9153e27760e3ed812
```

one line per registry package: name, version, the registry's name and the
archive's sha256. path packages aren't in it. commit it: a clone on another
machine gets the same bytes, and a build never moves a pin. only `get`,
`update`, `remove`, `tidy` and auto-add change it, and each says how.

an old git-format lock is ignored with a note and resolved again.

## commands

### mbuild search [TEXT]

lists the packages of every registry (the order `get` asks them, from any
directory): name, newest version that isn't yanked, description and the
`export fn` names of that version's archive, which it fetches and checks like
a dependency's. `TEXT` keeps the packages with it, in any case, in the name,
description or a function name. `-q` prints names only, `--offline` uses the
cached indexes and archives and says which one is missing. a name found in two
registries is shown for each, with `(registry NAME)`. a registry in mbuild's own
format has no list of its packages, so over http only those already in the
download cache are searched.

`search` and `info` work without a compiler: when mbuild.mettle can't be
evaluated, the registries it declares are skipped with one note, and
`MBUILD_REGISTRY` or the default is used. `mbuild __complete packages` does the
same, quietly.

```text
$ mbuild search banner
textfmt v0.1.0  text formatting
  fns: tf_banner

vecmath v0.3.0
  fns: vm_banner, vm_one
$ mbuild search nothing
error: no package matches nothing
```

### mbuild info PKG[@VERSION]

shows one package, like `mix hex.info`: the newest stable version that isn't
yanked (or the one asked for: `@v1.0.0`, `@1.0.0`, or a line like `@v1`), its
description and the first paragraph of its README, license, source, registry,
every version (yanked ones marked), the dependencies of the shown version and
every exported function with its full signature and the `//` or `///` comment
directly above it, file by file. the archive is fetched and checked like a
dependency's. a registry with package pages (the Mettle project's) adds a
`Docs:` line with the page. `--readme` prints the whole README.md as is, or
says the package has none and lists the functions. `--offline` uses the cache.
an unknown name gets the same errors as `get`, with a did-you-mean. `mbuild info .`
is this project and `mbuild info NAME` an `mb_dep_path` dependency, read from
their directories the same way (with a `Path:` row and no archive).

```text
$ mbuild info textkit
textkit 1.1.0

  textkit test package

  Small text helpers: shout, twice.
  No allocation.

  License:       MIT
  Source:        https://example.com/textkit
  Registry:      default
  Versions:      1.1.0, 1.0.0

  Functions:
    extra.mettle
      fn tk_twice(s: string) -> string
    textkit.mettle
      // Appends a bang to s.
      // Keeps the case.
      fn tk_shout(s: string) -> string

      /// The version of this textkit.
      fn tk_version() -> string
$ mbuild info gret
error: no registry has a package named gret (searched default)
  help: did you mean greet? (in registry default)
```

### mbuild get NAME[@VERSION]...

adds or changes a dependency (default: the newest version), then checks
every bin still compiles. if it doesn't, `mbuild.mettle` and `mbuild.lock`
are put back (`--no-verify` takes it anyway, `--test` runs the tests too).

```text
$ mbuild get strutil@v1.0.0
    Updating strutil v1.1.0 -> v1.0.0
    Updating mbuild.mettle: mb_dep("strutil", "v1.0.0")
   Resolving dependencies
    Fetching strutil v1.0.0 (default)
   Verifying 1 bin for linux
    Verified
$ mbuild get strutil@v9
error: strutil has no version v9 (required by the command line)
  help: available versions: v1.0.0, v1.1.0, v2.0.0-rc.1
```

### mbuild remove NAME...

```text
$ mbuild remove strutil
    Removing strutil from mbuild.mettle
    Removing mbuild.mettle: mb_dep("strutil", "v2.0.0-rc.1")
   Resolving dependencies
   Verifying 1 bin for linux
error: removing strutil breaks this project:
    src/main.mettle:2: Could not resolve imported file 'strutil/strutil' (import chain: main.mettle) (E0006)
  Restored mbuild.mettle and mbuild.lock
  help: fix the code first, or run it anyway and fix the code afterwards: `mbuild remove strutil --no-verify`
```

### mbuild update [NAME...]

moves each requirement to the newest version in its compatibility line and
verifies the build. a version that breaks your code is held back, and the
newest one that works is taken:

```text
$ mbuild update
    Updating mbuild.mettle: mb_dep("apilib", "v1.2.0")
   Verifying 1 bin for linux
    Updating mbuild.mettle: mb_dep("apilib", "v1.1.0")
    Updating mbuild.mettle: mb_dep("apilib", "v1.1.0")
     Updated apilib v1.0.0 -> v1.1.0
        Held apilib v1.2.0: src/main.mettle:5: Function 'al_add' expects 3 arguments, got 2 (E0003)
       Newer apilib v2.0.0 is a new compatibility line (v2): `mbuild update --major apilib`
     Summary 1 updated, 1 held back, 1 new line available
```

`--major` crosses into new lines, `--all` also raises packages only your
dependencies require (recording them in `mbuild.mettle`), `--dry-run` shows
the plan.

### mbuild outdated

```text
$ mbuild outdated
NAME     CURRENT  COMPATIBLE  LATEST             REQUIRED BY
strutil  v1.0.0   v1.1.0      v2.0.0-rc.1 (pre)  vecmath v0.1.0
vecmath  v0.1.0   -           v0.3.0 (new line)  mbuild.mettle
```

### mbuild tidy

adds packages your files import but `mbuild.mettle` doesn't declare, and
removes the ones nothing imports:

```text
$ mbuild tidy
    Removing strutil (not imported)
    Removing mbuild.mettle: mb_dep("strutil", "v1.1.0")
   Resolving dependencies
    Updating strutil v1.1.0 -> v1.0.0
   Verifying 1 bin for linux
    Verified
```

it also moves hand-written `mettle.deps` lines into `mbuild.mettle` as
`mb_dep_path` calls, and dependency calls in `fn project()` into
`fn deps()`, each line as written:

```text
$ mbuild tidy
      Moving mbuild.mettle: 1 line from fn project() into fn deps()
   Verifying 1 bin for linux
    Verified
```

### mbuild deps [--tree]

```text
$ mbuild deps
strutil v1.1.0 (default)
textfmt v0.1.0 (default)
```

a dependency whose bins this project builds ([`mb_dep_bin`](project.md#bins))
says so:

```text
meosql (path ../meosql) [native: C] [bins built here: server]
```

### mbuild fetch and --offline

`mbuild fetch` downloads everything the lock names into the download cache,
so builds work with `--offline`:

```text
$ mbuild fetch
   Resolving dependencies
     Fetched 2 package(s); builds can now run with --offline
```

`--locked` (for CI) fails instead of changing `mbuild.mettle` or the lock:

```text
$ mbuild --locked get strutil@v1.0.0
error: mbuild get would change mbuild.mettle, and --locked forbids it
  help: run it without --locked
```

### mbuild vendor

copies every package into `vendor/`. while `vendor/` matches the lock,
builds use it and never touch a registry. `mbuild vendor --remove` deletes
it.

```text
$ mbuild vendor
    Vendored 2 package(s) into vendor/
```

## registries

the `default` registry is the Mettle project's,
<https://the-mettle-project.github.io/Mettle/registry/>, unless
`$MBUILD_REGISTRY` names another:

```mettle
fn deps() {
  mb_dep("hmac", "1.0.0");
}
```

```mettle
import "hmac";            // hmac.mettle in the package's root
import "hmac/other";      // another file in it
```

mbuild reads both registry kinds: the mettle one (`v1/index.json` and plain
tar archives, each with a `mettle.package`) and its own (`mbuild publish`).
a mettle package's `require` lines are its dependencies, from the same
registry; versions there have no `v` (`1.0.0` means `v1.0.0`). archives are
checked against the index's SHA-256 and listed before extraction, as for
mbuild's own. packages go into the mettle registry through the mettle
repository's `website/registry.py`, so `mbuild publish` and `yank` refuse it.
the bare `import "hmac";` needs a compiler that loads a package's main
module; older ones need `import "hmac/hmac";`.

declare more in `fn project()`; they're searched in call order, then
`default`:

```mettle
  mb_registry("corp", "https://pkgs.example.com/mettle");
  mb_registry("mine", "../myreg");
```

a URL is `https://...` (`http://` only for localhost), `file:///abs/dir`,
or a plain path (relative to the project root).

a package comes from the registry `mb_dep_from` names, else the first one
that has it; once locked, only the locked registry is asked. a registry that
fails for any reason other than "not found" stops the search, so a flaky
private registry never falls through to a public one. **put private
registries first**, so a public package with the same name can't take the
place of yours.

dependencies' own `mb_registry` calls are ignored: your project decides.

### mirrors

`MBUILD_REGISTRY_<NAME>` (upper case, `-` becomes `_`) or
`mb_registry(NAME, url)` in `mbuild.local.mettle` points a registry
somewhere else. the lock records registry names, not URLs, so a mirror that
serves the same files changes nothing.

### private registries

mbuild downloads with `curl --netrc-optional`, so an HTTPS registry behind
basic auth works with an entry in `~/.netrc` (`_netrc` on windows):

```text
machine pkgs.example.com login me password s3cret
```

## integrity

archives are checked against the index when downloaded, against the lock
before every extraction, and the lock against the index on every resolve:

```text
$ mbuild build
   Resolving dependencies
error: strutil v1.1.0 from registry default does not match mbuild.lock
    mbuild.lock   sha256:b825cfc54e55df0c...
    registry      sha256:e31ca7ac9da53786... (/srv/registry/pkg/strutil/strutil-v1.1.0.tar.gz)
  a published version never changes; the registry or the download was tampered with
  help: if you trust the new bytes, delete the strutil line from mbuild.lock and build again (review the change first)
```

archives holding links, absolute paths or `..` are refused. a registry
package's `mbuild.mettle` is never compiled or run on your machine; mbuild
reads the manifest frozen when it was published.

## yanked versions

a yanked version is never picked for a new requirement. one already in
your lock still builds, with a warning that says how to move off it:

```text
warning: yanky v1.0.1 is yanked in registry default; no later version of line v1 exists; `mbuild get yanky@v1.0.0` moves back to v1.0.0
```

## publishing

publishing writes into a directory: the registry itself, or a local copy
of the site that serves it. make one:

```text
$ mbuild registry init ~/www/registry --name mine
     Created registry mine in /home/you/www/registry
```

a package needs a version in `mb_package` and an `init.rules`
([packages](packages.md); `mbuild init --package` writes one); an
`AGENT.rules` is optional.
`--dry-run` shows what would go in:

```text
$ mbuild publish --dry-run --to ~/www/registry
   Verifying 1 bin for linux
   Packaging greet v0.1.0 (6 files, 1.4 KB)

files:
  AGENT.rules
...
manifest:
[package]
...
$ mbuild publish --to ~/www/registry
   Verifying 1 bin for linux
   Packaging greet v0.1.0 (6 files, 1.4 KB)
   Published greet v0.1.0 to /home/you/www/registry (sha256 c64fc9e6)
  next: upload /home/you/www/registry to the host that serves it
```

without `--to`, it writes into the registry named by `--registry` (default
`default`) if that one is a path or `file://` URL.

before writing, publish checks:

- the version isn't published yet;
- `init.rules` exists and runs with its defaults ([packages](packages.md));
- no `mb_dep_path` (users couldn't resolve it), and every `mb_dep_path_v`
  package already in the registry (below); replacements get a warning,
  since users ignore them;
- the API against the newest earlier version in the same line: a removed or
  changed export needs a new line;
- every bin builds for every target that has a compiler (`--no-verify` skips
  this).

```text
$ mbuild publish
    Fetching greet v1.0.0 (registry)
error: greet v1.1.0 breaks the API of v1.0.0 (inside line v1, which should not break):
    changed  fn gr_hello(who: string) -> string
          -> fn gr_hello(who: string, loud: bool) -> string
  help: a breaking change needs a new line: publish v2.0.0 (or pass --allow-breaking)
```

what gets packed: `mb_publish_include(csv)` when given, else every file
except `build/`, `.mbuild/`, `vendor/`, `dist/`, `reports/`, dot-files, `mbuild.lock`,
`mbuild.local.mettle`, `mettle.deps` and subdirectories with their own
`mbuild.mettle` (nested packages publish on their own). `mbuild.mettle`, `init.rules` and
`AGENT.rules` (when there is one) always go in. links, files over 16 MB, keys
(`*.pem`, `*.key`, `*.p12`, `id_rsa`, ...) and files outside the package are
refused, and so are dot-files, `reports/` and `mbuild.local.mettle` even when
`mb_publish_include` names them.

a published version can't be deleted, because locks name it. yank it
instead (`--undo` takes it back):

```text
$ mbuild yank greet@v0.1.1 --to ~/www/registry
      Yanked greet v0.1.1 in /home/you/www/registry
```

### several packages in one repository

`mb_dep_path_v(name, path, version)` builds `name` from `path` like
`mb_dep_path`, and publishes as `mb_dep(name, version)`. the package at
`path` must be `version` or a later one of its line; `""` takes whatever it
is. `mb_version_from(dir)` in `fn project()` (with `mb_package(name, "")`)
gives a package the version of the one in `dir`, for sub-packages released
with their parent.

```mettle
fn deps() {
  mb_dep_path_v("raize_core", "libs/core", "v0.1.0");
  mb_dep_path_v("raize_signal", "libs/signal", "v0.1.0");   // which needs ../core
}
```

```text
$ mbuild deps
raize_core v0.1.0 (path libs/core)
raize_signal v0.1.0 (path libs/signal)
$ mbuild publish --to /home/me/reg
error: raize_core v0.1.0 (libs/core) is not in /home/me/reg
  help: publish it first, or pass --with-path-deps
$ mbuild publish --to /home/me/reg --with-path-deps
   Verifying 1 file for linux
   Packaging raize_core v0.1.0 (4 files, 905 B)
   Published raize_core v0.1.0 to /home/me/reg (sha256 59546b2c)
    Skipping raize_core v0.1.0 (../core): already in /home/me/reg
   Verifying 1 file for linux
   Packaging raize_signal v0.1.0 (4 files, 963 B)
   Published raize_signal v0.1.0 to /home/me/reg (sha256 e90c3535)
   Verifying 1 bin for linux
   Packaging raize v0.1.0 (4 files, 1.0 KB)
   Published raize v0.1.0 to /home/me/reg (sha256 b672ff55)
  next: upload /home/me/reg to the host that serves it
$ mbuild build      # after libs/core went back to 0.0.9
error: raize_core: libs/core is v0.0.9, but mbuild.mettle requires v0.1.0
```

`--with-path-deps` publishes each path package first, its own ones before
it, and skips a version the registry has. the published `raize` manifest
says `raize_core = "v0.1.0"`; nested packages are never in the root's
archive. `mbuild get raize_core@v0.2.0` edits the version argument.

### the registry layout

```text
registry.toml                     [registry] format = 1, name = "mine"
index/greet                       one line per version
pkg/greet/greet-v0.1.0.tar.gz     the files
pkg/greet/greet-v0.1.0.toml       the manifest, frozen at publish time
```

everything except `index/` is immutable, so a CDN can cache it forever.

packages are extracted into `.mbuild/deps/<name>/`; downloads are kept
across projects in `$MBUILD_HOME/registry/<registry>@<hash>/`.
