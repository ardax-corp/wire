# wire

A build tool for [Coil](https://github.com/ardax-corp/coil-lang) projects, written in Coil.
`wire` runs the recipes of a `wire.toml` as a build graph: each recipe after
what it needs, and only when something it depends on changed.

```sh
wire                 # build the default recipe
wire app test        # build these two and what they need
wire --list          # the recipes
wire --graph dist    # what `dist` needs, as a tree
wire -n app -p dev   # what would run, with [profile.dev]
```

`spool wire …` and `coil wire …` run it too. The Coil website documents
it at `/docs/tools/wire`.

## Install

`spool setup` installs wire into `~/.coil/bin` beside coil, from this
repository's release on the same channel (checked against `SHA256SUMS`),
and `spool self-update` keeps it current; `spool setup --wire-only` adds it
to an existing install. Or take `wire-<triple>` from the releases page.

> Status: early, but complete for v1: recipes and built-in steps build
> cached, in parallel, with an output store, `--strict`, `--watch`,
> `--init` and shell completions.

## wire.toml

```toml
[wire]
version = 1                 # schema version
default = "app"             # what a bare `wire` builds

[vars]                      # ${name} in any string; $$ is a literal $
build = "release"
out = "target"

[profile.dev]               # wire -p dev: overrides [vars]
build = "dev"

[env]
pass = ["PATH", "HOME"]     # the only host variables steps see
set = { LANG = "C" }

# A command recipe: inputs, outputs, commands (no shell unless shell = true).
[recipe.schemas]
description = "Generate Coil from the JSON schemas"
in  = ["schema/**/*.json", "tools/gen.coil"]
out = ["src/gen/schema.coil"]
run = ["coil tools/gen.coil --allow-read --allow-write -- schema src/gen"]

# A built-in step.
[recipe.app]
use   = "coil.exe"
entry = "src/main.coil"
needs = ["schemas"]
profile = "${build}"        # coil's build profile (dev, release, size, or spool's [profile.NAME])
out   = ["${out}/app"]

[recipe.dist]               # a group: only needs
needs = ["app"]
```

Keys of a recipe:

| Key | Meaning |
| --- | --- |
| `description` | One line for `wire --list` |
| `needs` | Recipes that run first |
| `in` | Input files and globs, relative to `wire.toml` |
| `out` | Declared outputs |
| `run` | Commands, in order |
| `shell` | `true`: run each command through the system shell: `sh -c`, or `cmd /c` on Windows (`sh -c` there too under MSYS2 and Git Bash, which set `MSYSTEM`) |
| `use` | A built-in step: `coil.exe`, `coil.ccoil`, `coil.obj`, `coil.lib`, `coil.test`, `copy`, `fetch` |
| `cwd`, `env` | Working directory and extra variables for this recipe |
| `always` | Run every time; never cached |
| `console` | Run a program rather than build something: see [Console recipes](#console-recipes) |
| `target` | Cross triple for `coil.*` steps |

Built-ins take their own keys: `entry`, `profile`, `flags`, `roots` (`coil.*`),
`paths` (`coil.test`), `from` / `to` (`copy`), `url` / `sha256` (`fetch`).
Unknown keys are errors with the line they are on.

## Built-in steps

| `use` | Runs | Writes (when `out` is not given) |
| --- | --- | --- |
| `coil.exe` | `coil package … -o OUT ENTRY` | `target/NAME` (`.exe` on Windows) |
| `coil.obj` | `coil package --emit obj …` | `target/NAME.o` |
| `coil.lib` | `coil package --emit lib …` (a static library for a C host) | `target/libNAME.a` |
| `coil.ccoil` | `coil compile …` | `target/NAME.ccoil` |
| `coil.test` | `coil test … PATHS` (default `tests`) | nothing |
| `copy` | copies `from` (a file, or every file under a directory) to `to` | `to` |
| `fetch` | downloads `url` with curl and checks `sha256` | its one `out` |

The `coil.*` steps compile with the flags spool gives coil for the project
(`spool flags --json`: module roots, grants, packaging flags), so they build
exactly as `spool build` would; wire asks `$SPOOL` (set by `spool wire`) or
`spool` on `PATH`. `profile` picks coil's build profile: `dev`, `release`
(coil's default for `coil package`), `size`, or a `[profile.NAME]` of the
project's `coil.toml`, which spool expands to coil flags (`spool flags
--profile NAME`). `flags` adds more coil flags, `roots` more module roots.
(`opt` still passes a hidden `-O` level for CI and benchmark setups.)

A `[profile.NAME]` in `wire.toml` is wire's own: it overrides `[vars]` for
`wire -p NAME`. To switch coil's profile with it, put the name in a var, as
the example above does (`profile = "${build}"`). With a `target` (or `wire --target TRIPLE`) they build for
another OS or CPU into `target/TRIPLE/`. Their key covers spool's flags,
the coil binary, `coil.toml`, `coil.lock` and every `.coil` file under the
project's own module roots, since coil writes no dependency file.

## Command line

```text
wire [RECIPE...] [flags]

  -p, --profile NAME     apply [profile.NAME] over [vars]
  -s, --set KEY=VALUE    override one variable
  -t, --target TRIPLE    build coil.* steps for this target
  -f, --file PATH        another wire.toml (default: search upward)
  -l, --list             the recipes
  -g, --graph [--dot]    the dependency tree (or Graphviz dot)
  -n, --dry-run          what would run and why, in order
      --why RECIPE       why RECIPE would run, or that it is up to date
  -B, --rebuild          build the named recipes even when up to date
      --clean [RECIPE…]  remove outputs (all, and .wire/, when none named)
  -j, --jobs N           run up to N recipes at once (default: the CPUs)
  -k, --keep-going       after a failure, build what does not depend on it
      --plain            no progress line, even on a terminal
      --strict           one job at a time; fail a step that writes outside its out
  -w, --watch            build, then build again whenever a file changes
      --poll             with --watch: check every 500 ms instead of asking the OS
      --init             write a wire.toml for the spool project here
      --completions SH   tab completion for bash, zsh or fish
      --names            the recipe names, one per line
  -q, --quiet / -v, --verbose
```

Tab completion: `eval "$(wire --completions bash)"` (or `zsh`), or
`wire --completions fish | source`.

Exit status: 0 done, 1 a step failed, 2 a bad command line or `wire.toml`.

## Running

Recipes run as soon as what they need is done, up to `-j` at once (the
number of CPUs by default). A recipe's output is held until it ends and
shown in one piece, only when it fails (or with `-v`), so parallel logs do
not interleave. `-j 1 -v` lets commands write straight to the terminal.
On a terminal, a progress line shows what is running (`--plain` turns it
off; it is off with `-q`, `-v` and when `CI` is set).

Ctrl+C reaches the running commands directly (they share wire's process
group); SIGTERM to wire ends them too. wire then stops, keeping what it
recorded of the recipes that finished.

### Console recipes

A recipe with `console = true` runs a program for you (a game, a server,
a REPL, a benchmark) rather than building something. It runs alone, after
what it needs, with wire's terminal: its output goes straight to the screen,
it reads wire's stdin, and it sees wire's whole environment (`[env] set`
and its own `env` on top), so `DISPLAY`, `VK_*` or the program's own
settings reach it without listing them in `[env] pass`. It is never cached.
It takes `run` commands only, not `use`.

```toml
[recipe.play]
needs = ["app"]
console = true
run = ["${out}/app --level 1"]
```

## What gets rebuilt

Each recipe has a key: a SHA-256 over its definition, its environment,
the programs its commands start, the contents of its `in` files and the
output hashes of the recipes it needs. A recipe runs when its key changed,
when one of its outputs is missing or was changed, with `-B`, or when it
has `always = true`. A recipe with commands but neither `in` nor `out` runs
every time, since there is nothing to compare.

Because dependents key on what a need produced, a need that rebuilds to the
same bytes stops there: nothing after it runs.

wire keeps this in `.wire/` next to `wire.toml`: `state` (each recipe's
key, output hash and the facts behind them, for `--why`) and `stat` (file
hashes by size and mtime, so unchanged files are not read again; a file
modified in the second it was hashed is read again next time).

### The output store

After a recipe builds, wire keeps a copy of its outputs in `.wire/cas/`,
by content. When a recipe's key matches one it built before (you switched
branches and back, or undid an edit), wire puts those outputs back instead
of running it. Files over 64 MiB are not kept unless the recipe says
`cas = true`; `cas = false` keeps nothing. After each build the store is cut
to `[wire] cas_limit_mb` (2048 by default; 0 turns it off), dropping what was
used least recently. `wire --clean` empties it.

### Undeclared writes

wire does not sandbox steps. `wire --strict` (for CI) runs one step at a
time, compares the project tree before and after each, and fails a step
that added, changed or removed a file outside its `out`.

### Watching

`wire -w RECIPE` builds, then builds again when a file other than a declared
output changes. The operating system reports changes (the stdlib's
`io::watch`: inotify on Linux, FSEvents on macOS, ReadDirectoryChangesW on
Windows), so an idle watch costs nothing. A burst of changes, such as an
editor's save, starts one build once 100 ms pass with no more. A file saved
while a build runs starts the next build when it ends.

`--poll` checks the project every 500 ms instead, for file systems that send
no notifications (some network and container mounts). wire also polls,
and says so, where the OS gives it no watcher.

## Building

wire builds with [spool](https://github.com/ardax-corp/spool):

```sh
spool install --locked
spool build -o target/wire
spool test
WIRE=target/wire scripts/smoke.sh
```

`scripts/self_build.sh TRIPLE OUT [CHANNEL]` does the same with the spool
and coil of a release channel, as CI does.

## Releases

Like spool and coil: CI on every pull request and push to `main`; after a
green run on `main`, `edge.yml` rebuilds the rolling `edge` pre-release
(`wire-<triple>.tar.gz`, the bare `wire-<triple>`, and `SHA256SUMS`) for
x86_64 and aarch64 Linux, x86_64 Linux musl, aarch64 and x86_64 macOS and
x86_64 Windows (gnu). A `v*` tag builds the same set into a release of its
own, which the `stable` channel resolves to.
