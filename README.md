# wire

A build tool for [Coil](https://github.com/ardax-corp/coil-lang) projects, written in Coil.
`wire` runs the recipes of a `wire.toml` as a build graph: each recipe after
what it needs, and (once caching lands) only when its inputs changed.

```sh
wire                 # build the default recipe
wire app test        # build these two and what they need
wire --list          # the recipes
wire --graph dist    # what `dist` needs, as a tree
wire -n app -p dev   # what would run, with [profile.dev]
```

`coil wire …` and `spool wire …` will forward to it.

> Status: early. Reading and checking `wire.toml`, the build order, `--list`,
> `--graph` and `--dry-run` work; running steps, caching and the built-in
> steps land next.

## wire.toml

```toml
[wire]
version = 1                 # schema version
default = "app"             # what a bare `wire` builds

[vars]                      # ${name} in any string; $$ is a literal $
opt = "3"
out = "target"

[profile.dev]               # wire -p dev: overrides [vars]
opt = "0"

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
opt   = "${opt}"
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
| `shell` | `true`: run each command through the system shell |
| `use` | A built-in step: `coil.exe`, `coil.ccoil`, `coil.obj`, `coil.lib`, `coil.test`, `copy`, `fetch` |
| `cwd`, `env` | Working directory and extra variables for this recipe |
| `always` | Run every time; never cached |
| `target` | Cross triple for `coil.*` steps |

Built-ins take their own keys: `entry`, `opt`, `flags`, `roots` (`coil.*`),
`paths` (`coil.test`), `from` / `to` (`copy`), `url` / `sha256` (`fetch`).
Unknown keys are errors with the line they are on.

## Command line

```text
wire [RECIPE...] [flags]

  -p, --profile NAME     apply [profile.NAME] over [vars]
  -s, --set KEY=VALUE    override one variable
  -f, --file PATH        another wire.toml (default: search upward)
  -l, --list             the recipes
  -g, --graph [--dot]    the dependency tree (or Graphviz dot)
  -n, --dry-run          what would run, in order
```

Exit status: 0 done, 1 a step failed, 2 a bad command line or `wire.toml`.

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
