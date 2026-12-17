# dependencies

packages come from a registry: static files that any web host, file share
or local directory can serve. the compiler's package manager, `mettle pkg`,
resolves, downloads and checks them; mbuild drives it from `mbuild.mettle`.
local packages can also be used straight from a directory.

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
`src/core/scale.mettle`, for its users and for its own files. `mbuild
publish` moves the import root's files to the root of the published package,
where `mettle pkg` maps it. the directory must exist inside the package:

```text
$ mbuild check
error: mbuild.mettle:5: mb_import_root("lib"): lib is not a directory
```

### adding a dependency by importing it

when an import's first component isn't a dependency yet, mbuild asks the
registry for the name, adds its newest version to `mbuild.mettle`, and
builds:

```text
$ mbuild run
      Adding strutil v1.1.0
      Adding mbuild.mettle: mb_dep("strutil", "v1.1.0")
   Installed strutil 1.1.0
   Compiling hello (linux, debug)
    Finished in 0.0s
     Running build/linux/debug/hello
hi!
```

a name the registry lacks is left to the compiler's error. `--locked`
refuses to add anything.

## declaring dependencies

in `fn deps()` of `mbuild.mettle`:

```mettle
fn deps() {
  mb_dep("strutil", "v1.1.0");               // from the registry
  mb_dep_from("corp", "auth", "v2.0.0");     // from the registry named corp
  mb_dep_path("widgets", "../widgets");      // a local directory with its own mbuild.mettle
}
```

| version | means |
|---|---|
| `"v1.2.0"` | 1.2.0 or a later 1.x.y, the highest anyone asks for (below) |
| `"v1.2"`, `"v1"` | the newest matching version, kept in `mettle.package` once picked |
| `"latest"` | the newest version, kept in `mettle.package` once picked |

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

## versions

on each build mbuild writes `mettle.package` from the `mb_dep` calls of your
project and its path packages, then runs `mettle pkg install` when that file
changed, `mettle.lock` doesn't match it, or an installed package is missing:

```text
# mbuild writes this file from mbuild.mettle
name = mvs
version = 0.1.0
require = strutil 1.0.0
require = vecmath 0.2.0
```

`mettle pkg` walks the `require` lines of every package and picks, for each,
the highest version anyone names. here `vecmath 0.2.0` requires
`strutil 1.1.0` and the project asks for `1.0.0`:

```text
$ mbuild deps --tree
   Installed strutil 1.1.0
   Installed vecmath 0.2.0
mvs 0.1.0
|-- vecmath v0.2.0 (registry) [native: C; c libs: m]
`-- strutil v1.1.0 (registry) (requires v1.0.0)
$ mbuild why strutil
strutil v1.1.0 (registry)
required by:
  mbuild.mettle (v1.0.0)
  vecmath 0.2.0 (1.1.0)
imported by:
  src/main.mettle
```

a version is a minimum inside one major version, and `0.x` counts as one
major version. a program holds one major version of a package:

```text
$ mbuild build
error: mettle pkg install: new2 1.0.0 needs apilib 2.0.0, and old 1.0.0 needs apilib 1.0.0. Two major versions of one package cannot share a program
```

`mb_replace_version(name, version)` in `fn deps()` sets the version
`mettle.package` requires. `mb_replace_path(name, dir)` takes the package
from a directory: in `mbuild.mettle` it leaves `mettle.package`, and in
`mbuild.local.mettle` ([project](project.md#mbuildlocalmettle)) it keeps
the registry version in `mettle.package` and `mettle.lock` and maps the
name to the directory in `mettle.deps`, above the line `mettle pkg` writes.
files of other registry packages still see the registry version.

## mettle.lock

```text
mettle-lock-1
require	strutil	1.0.0
require	vecmath	0.2.0
package	strutil	1.1.0	8f6225d596b5cd318916b7d88d8e1220479a24421e4280d969a7f79ff2206493
package	vecmath	0.2.0	e68b3fcebdf82b9116fe5e04557521a2a174715535ce9422fbefbcddc6602a63
```

`mettle pkg` writes it: the requirements it resolved, then every package with
its version and sha256. commit `mettle.package` and `mettle.lock`: a clone
gets the same bytes, and `mettle pkg install` works there without mbuild.
an old `mbuild.lock` is deleted on the first build.

the packages go into `.mettle/packages/NAME-VERSION`, which ignores itself
in git. `.mbuild/deps/NAME` links to each, so a flag like
`-I,.mbuild/deps/alph/ports/host` holds across versions. `mettle pkg` adds a
`NAME=.mettle/packages/NAME-VERSION` line to `mettle.deps` for each package
you require, below mbuild's block:

```text
# >>> mbuild: generated, edits inside this block are overwritten
mvs=.
mbuild=./.mbuild/api/mbuild
# <<< mbuild
strutil=.mettle/packages/strutil-1.1.0
vecmath=.mettle/packages/vecmath-0.2.0
```

a path package's block maps the registry packages it requires to the
project's `.mettle/packages`.

## commands

### mbuild search [TEXT]

runs `mettle pkg search`: one line per package, its newest version and its
description. `TEXT` matches the name or the description, in any case.

```text
$ mbuild search tls
mtls                     0.2.2      TLS 1.3 and 1.2 client and server in pure Mettle
```

### mbuild info PKG[@VERSION]

shows one package: the newest version that isn't yanked (or the one asked
for: `@v1.0.0`, `@1.0.0`, or `@v1` for the newest 1.x.y), its description
and the first paragraph of its README, license, source, registry, every
version (yanked ones marked), what it requires, and every exported function
with its full signature and the `//` or `///` comment directly above it,
file by file. `mettle pkg` installs the version under `$MBUILD_HOME/info`.
`--readme` prints the whole README.md as is, or says the package has none and
lists the functions. `mbuild info .` is this project and `mbuild info NAME`
an `mb_dep_path` dependency, read from their directories the same way (with a
`Path:` row).

```text
$ mbuild info sha256
sha256 1.0.0

  SHA-256 over bytes, streams and strings, checked against the NIST vectors

  FIPS 180-4 SHA-256. No allocation and no imports.

  License:       Apache-2.0
  Registry:      https://the-mettle-project.github.io/Mettle/registry/v1
  Versions:      1.0.0

  Functions:
...
```

### mbuild get NAME[@VERSION]...

adds or changes a dependency (default: the newest version), then checks
every bin still compiles. if it doesn't, `mbuild.mettle`, `mettle.package`
and `mettle.lock` are put back (`--no-verify` takes it anyway, `--test` runs
the tests too).

```text
$ mbuild get strutil@v1.0.0
    Updating strutil v1.1.0 -> v1.0.0
    Updating mbuild.mettle: mb_dep("strutil", "v1.0.0")
   Installed strutil 1.0.0
   Verifying 1 bin for linux
    Verified
$ mbuild get strutil@v9
error: the registry has no version of strutil that v9 accepts (it has 1.1.0, 1.0.0)
```

### mbuild remove NAME...

```text
$ mbuild remove strutil
    Removing strutil from mbuild.mettle
    Removing mbuild.mettle: mb_dep("strutil", "v1.1.0")
   Verifying 1 bin for linux
error: removing strutil breaks this project:
    src/main.mettle:2: Could not resolve imported file 'strutil/strutil' (import chain: main.mettle) (E0006)
  Restored mbuild.mettle, mettle.package and mettle.lock
  help: fix the code first, or run it anyway and fix the code afterwards: `mbuild remove strutil --no-verify`
```

### mbuild update [NAME...]

moves each requirement to the newest version of its major version and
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
       Newer apilib v2.0.0 is a new major version: `mbuild update --major apilib`
     Summary 1 updated, 1 held back, 1 new line available
```

`--major` crosses into new major versions, `--all` also raises packages only your
dependencies require (recording them in `mbuild.mettle`), `--dry-run` shows
the plan.

### mbuild outdated

```text
$ mbuild outdated
NAME     CURRENT  COMPATIBLE  LATEST  REQUIRED BY
strutil  1.1.0    -           -       mbuild.mettle
vecmath  0.2.0    0.3.0       -       mbuild.mettle
```

### mbuild tidy

adds packages your files import but `mbuild.mettle` doesn't declare, and
removes the ones nothing imports:

```text
$ mbuild tidy
    Removing strutil (not imported)
    Removing mbuild.mettle: mb_dep("strutil", "v1.1.0")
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
strutil v1.1.0 (registry)
textfmt v0.1.0 (registry)
```

a dependency whose bins this project builds ([`mb_dep_bin`](project.md#bins))
says so:

```text
meosql (path ../meosql) [native: C] [bins built here: server]
```

### mbuild fetch and --locked

`mbuild fetch` runs `mettle pkg install`, which installs and checks every
package `mettle.lock` names. `mettle pkg` keeps archives in its cache
(`METTLE_CACHE`, else `~/.cache/mettle`), so a later install needs no
network.

`--locked` (for CI) fails instead of changing `mbuild.mettle`,
`mettle.package` or `mettle.lock`, and passes `--frozen` to `mettle pkg
install`:

```text
$ mbuild --locked get strutil@v1.0.0
error: mbuild get would change mbuild.mettle, and --locked forbids it
  help: run it without --locked
```

## the registry

`mettle pkg` reads one registry. with nothing set it reads the compiler's
default, <https://the-mettle-project.github.io/Mettle/registry/>, or the one
`METTLE_REGISTRY` names. mbuild passes `METTLE_REGISTRY` when the project
names one, in this order:

1. `MBUILD_REGISTRY_<NAME>` (upper case, `-` becomes `_`);
2. `mb_registry(NAME, url)` in `mbuild.local.mettle`, then in `mbuild.mettle`;
3. for `default`, `MBUILD_REGISTRY`.

`NAME` is `default` unless `mb_dep_from` names another registry. a project
that takes packages from two registries is refused, since `mettle pkg` reads
one.

```mettle
  mb_registry("default", "https://pkgs.example.com/mettle");
  mb_registry("default", "../myreg");
```

a URL is `https://...` (`http://` only for localhost), `file:///abs/dir`, or
a plain path (relative to the project root). mbuild adds `/v1` when the URL
lacks it. dependencies' own `mb_registry` calls are ignored: your project
decides.

`mettle pkg` checks every archive and every unpacked folder against
`mettle.lock`, and installs a package again when a file on disk changed. a
registry that reports another sha256 for a locked version stops the install:

```text
$ mbuild get badsum
error: mettle pkg install: badsum-1.0.0: downloaded sha256 dce06cfb..., expected 9f8e7d6c...
  Restored mbuild.mettle, mettle.package and mettle.lock
```

a yanked version is never picked for a new requirement. one a project
already requires still installs, with a warning:

```text
warning: yanky 1.0.1 is yanked
```

## publishing

publishing writes into a directory: the registry itself, or a local copy
of the site that serves it. make one:

```text
$ mbuild registry init ~/www/registry
     Created registry in /home/you/www/registry
```

a package needs a version in `mb_package`, `mb_meta("description", ...)`
and `mb_meta("license", ...)`, a `LICENSE` file, a `NAME.mettle` at its
import root (`import "NAME"` loads it) and an `init.rules`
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
mettle.package:
# mbuild writes this file from mbuild.mettle
name = greet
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
error: greet v1.1.0 breaks the API of v1.0.0 (inside line v1, which should not break):
    changed  fn gr_hello(who: string) -> string
          -> fn gr_hello(who: string, loud: bool) -> string
  help: a breaking change needs a new line: publish v2.0.0 (or pass --allow-breaking)
```

publish writes a `mettle.package` from `mbuild.mettle` into the staged
files, runs `mettle pkg pack` on them, and adds the release to
`v1/packages/NAME.txt` and `v1/index.txt`.

what gets packed: `mb_publish_include(csv)` when given, else every file
except `build/`, `.mbuild/`, `vendor/`, `dist/`, `reports/`, dot-files,
`mettle.package`, `mettle.lock`, `mbuild.local.mettle`, `mettle.deps` and
subdirectories with their own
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
it, and skips a version the registry has. the published `raize`
`mettle.package` says `require = raize_core 0.1.0`; nested packages are
never in the root's archive. `mbuild get raize_core@v0.2.0` edits the version argument.

### the registry layout

```text
v1/index.txt                    one line per package: name, newest live version, description
v1/packages/greet.txt           its description and one release line per version
v1/archives/greet-0.1.0.tar     the files, packed by mettle pkg pack
```

a release line holds the version, sha256, size, oldest compiler, `live` or
`yanked`, and the requirements. everything except `index.txt` and the
`packages/` files is immutable, so a CDN can cache it forever. the Mettle
project's registry takes packages through its repository's
`website/registry.py`.
