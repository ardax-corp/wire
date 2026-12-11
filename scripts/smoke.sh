#!/usr/bin/env bash
# End-to-end checks of a built wire on the projects in tests/fixtures.
#
#   WIRE=target/wire scripts/smoke.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
wire="${WIRE:-$root/target/wire}"
fixtures="$root/tests/fixtures"
fail=0

check() { # NAME EXPECTED-STATUS NEEDLE -- ARGS...
  local name="$1" want="$2" needle="$3"; shift 4
  local out status=0
  out="$("$wire" "$@" 2>&1)" || status=$?
  if [[ "$status" != "$want" ]]; then
    echo "FAIL $name: exit $status, want $want"; echo "$out" | sed 's/^/    /'; fail=1; return
  fi
  if [[ -n "$needle" ]] && ! grep -qF -- "$needle" <<<"$out"; then
    echo "FAIL $name: output lacks '$needle'"; echo "$out" | sed 's/^/    /'; fail=1; return
  fi
  echo "ok   $name"
}

cd "$fixtures/basic"
check "version" 0 "wire " -- --version
check "list marks the default" 0 "* app" -- --list
check "graph draws the tree" 0 "└─ test  [coil.test]" -- --graph dist
check "dot" 0 '"app" -> "schemas";' -- --graph --dot app
check "dry run orders needs first" 0 "[1/3] schemas" -- -n app
check "profile overrides vars" 0 "opt = 0" -- -n app -p dev
check "set overrides vars" 0 "opt = 1" -- -n app -s opt=1
check "unknown recipe exits 2" 2 "no recipe" -- nope
check "unknown profile exits 2" 2 "no profile" -- -n app -p nope

# Found from a subdirectory.
mkdir -p "$fixtures/basic/sub/dir"
cd "$fixtures/basic/sub/dir"
check "wire.toml found upward" 0 "* app" -- --list
cd "$fixtures/basic"
rm -rf "$fixtures/basic/sub"

# Errors carry the file and line.
tmp="$(mktemp -d)"
printf '[recipe.a]\nrun = "x"\nrnu = "y"\n' > "$tmp/wire.toml"
check "unknown key names its line" 2 "wire.toml:3:" -- -f "$tmp/wire.toml" a
printf '[recipe.a]\nneeds = ["b"]\n[recipe.b]\nneeds = ["a"]\n' > "$tmp/wire.toml"
check "cycle" 2 "a -> b -> a" -- -f "$tmp/wire.toml" a
rm -rf "$tmp"

# Running steps.
cd "$fixtures/run"
rm -rf build .wire
check "runs needs first and succeeds" 0 "[4/4] all" -- 
if [[ "$(cat build/upper.txt 2>/dev/null)" == "GENERATED" ]]; then echo "ok   outputs written in order"; else echo "FAIL outputs written in order"; fail=1; fi
check "a missing declared output fails" 1 "did not write its declared output" -- lies
check "a failing command shows its output" 1 "to-stderr" -- bad
check "keep-going skips dependents only" 1 "skipped (needs bad" -- -k after-bad all
SECRET=leak check "steps see only allowed variables" 0 "" -- env
rm -rf build .wire

# Caching: only what changed runs again.
tmp="$(mktemp -d)"
mkdir -p "$tmp/src"
cat > "$tmp/wire.toml" <<'TOML'
[wire]
default = "count"

[recipe.gen]
in = ["src/*.txt"]
out = ["build/gen.txt"]
shell = true
run = "mkdir -p build && cat src/*.txt | sort > build/gen.txt"

[recipe.count]
needs = ["gen"]
in = ["build/gen.txt"]
out = ["build/count.txt"]
shell = true
run = "wc -l < build/gen.txt > build/count.txt"
TOML
printf 'b\n' > "$tmp/src/a.txt"; printf 'a\n' > "$tmp/src/b.txt"
cd "$tmp"
check "first build runs everything" 0 "2 ran, 0 up to date" --
check "second build runs nothing" 0 "nothing to do, 2 up to date" --
check "dry run says up to date" 0 "[2/2] count  up to date" -- -n
printf 'a\n' > src/a.txt; printf 'b\n' > src/b.txt
check "why names the changed input" 0 "input changed: src/a.txt" -- --why gen
check "same output stops the rebuild" 0 "1 ran, 1 up to date" --
echo c > src/c.txt
check "a new input is noticed" 0 "input added: src/c.txt" -- --why gen
check "and everything downstream runs" 0 "2 ran, 0 up to date" --
rm build/count.txt
check "a removed output is rebuilt" 0 "output missing: build/count.txt" -- --why count
check "-B rebuilds the named recipe" 0 "1 ran, 1 up to date" -- -B count
check "clean removes outputs" 0 "removed 2 outputs" -- --clean
if [[ ! -e build/gen.txt && ! -e .wire ]]; then echo "ok   clean leaves no outputs or state"; else echo "FAIL clean leaves no outputs or state"; fail=1; fi
cd "$root"
rm -rf "$tmp"

# Parallel builds.
tmp="$(mktemp -d)"
cat > "$tmp/wire.toml" <<'TOML'
[recipe.a]
run = "sleep 1"
[recipe.b]
run = "sleep 1"
[recipe.c]
run = "sleep 1"
[recipe.all]
needs = ["a", "b", "c"]
[recipe.bad]
run = ["sh -c 'echo boom >&2; exit 2'"]
[recipe.after]
needs = ["bad"]
run = "true"
[recipe.mix]
needs = ["after", "a"]
TOML
cd "$tmp"
start=$(date +%s%N)
check "-j runs recipes at once" 0 "4 ran" -- -j 3 all
elapsed=$(( ($(date +%s%N) - start) / 1000000 ))
if (( elapsed < 2500 )); then echo "ok   three 1s recipes took ${elapsed}ms with -j 3"; else echo "FAIL three 1s recipes took ${elapsed}ms with -j 3"; fail=1; fi
check "a failed job's output comes in one block" 1 "--- bad" -- -j 2 -k mix
check "keep-going still builds the rest" 1 "[3/4] a" -- -j 2 -k mix
check "--jobs must be at least 1" 2 "at least 1" -- -j 0 all
cd "$root"
rm -rf "$tmp"

exit "$fail"
