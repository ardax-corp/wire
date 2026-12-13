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

# A console recipe: wire's stdin, live output, the whole host environment.
out="$(echo typed | SECRET=s3 "$wire" console 2>&1)" && grep -qF "console:typed:hi:s3" <<<"$out" \
  && echo "ok   console gets stdin and the host environment" \
  || { echo "FAIL console gets stdin and the host environment"; echo "$out" | sed 's/^/    /'; fail=1; }
check "console runs every time" 0 "console = true" -- --why console

# A wire run inside a console recipe keeps what it recorded.
WIRE_BIN="$wire" check "a nested wire builds" 0 "" -- nested
check "and the outer run keeps its record" 0 "nothing to do" -- inner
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

# Built-in steps: copy and fetch need nothing else.
tmp="$(mktemp -d)"
mkdir -p "$tmp/assets/img"
echo hi > "$tmp/assets/a.txt"; echo img > "$tmp/assets/img/b.txt"
echo data > "$tmp/data.bin"
sum="$(sha256sum "$tmp/data.bin" | cut -d' ' -f1)"
cat > "$tmp/wire.toml" <<TOML
[recipe.assets]
use = "copy"
from = "assets"
to = "build/assets"

[recipe.data]
use = "fetch"
url = "file://$tmp/data.bin"
sha256 = "$sum"
out = ["build/data.bin"]

[recipe.bad-sum]
use = "fetch"
url = "file://$tmp/data.bin"
sha256 = "00"
out = ["build/bad.bin"]
TOML
cd "$tmp"
check "copy copies a directory" 0 "1 ran" -- assets
[[ "$(cat build/assets/img/b.txt 2>/dev/null)" == "img" ]] && echo "ok   copied files land under to" || { echo "FAIL copied files land under to"; fail=1; }
check "fetch downloads and checks" 0 "1 ran" -- data
check "a wrong sha256 fails" 1 "not the 00 wire.toml expects" -- bad-sum
[[ ! -e build/bad.bin && ! -e build/bad.bin.part ]] && echo "ok   a failed fetch leaves nothing" || { echo "FAIL a failed fetch leaves nothing"; fail=1; }
cd "$root"
rm -rf "$tmp"

# The output store, --strict, --names, --completions.
tmp="$(mktemp -d)"
mkdir -p "$tmp/src"
cat > "$tmp/wire.toml" <<'TOML'
[wire]
cas_limit_mb = 1

[recipe.gen]
in = ["src/*.txt"]
out = ["build/gen.txt"]
shell = true
run = "mkdir -p build && cat src/*.txt > build/gen.txt && echo ran >> runs.log"

[recipe.big]
in = ["src/*.txt"]
out = ["build/big.bin"]
shell = true
run = "mkdir -p build && head -c 700000 /dev/urandom > build/big.bin"

[recipe.sneaky]
out = ["build/s.txt"]
shell = true
run = "mkdir -p build && echo s > build/s.txt && echo x > stray.txt"
TOML
cd "$tmp"
echo one > src/a.txt
check "store: first build" 0 "1 ran" -- gen
echo two > src/a.txt
check "store: changed input builds" 0 "1 ran" -- gen
echo one > src/a.txt
check "store: going back restores" 0 "restored from the store" -- gen
[[ "$(cat build/gen.txt)" == "one" && "$(wc -l < runs.log)" -eq 2 ]] && echo "ok   restored output is the old one, without running" || { echo "FAIL restored output is the old one, without running"; fail=1; }
check "store: big outputs" 0 "1 ran" -- big
echo three > src/a.txt
check "store: big outputs again" 0 "1 ran" -- big
blobs=$(find .wire/cas/blobs -type f | xargs -r du -cb | tail -1 | cut -f1)
(( ${blobs:-0} <= 1048576 )) && echo "ok   the store stays under cas_limit_mb" || { echo "FAIL the store holds $blobs bytes"; fail=1; }
check "--strict catches undeclared writes" 1 "wrote outside its \`out\`: added stray.txt" -- --strict sneaky
check "--names lists recipes" 0 "sneaky" -- --names
out="$("$wire" --completions bash)"; bash -n <<<"$out" && echo "ok   bash completion parses" || { echo "FAIL bash completion parses"; fail=1; }
cd "$root"
rm -rf "$tmp"

# --watch: a save while a build runs starts the next build.
tmp="$(mktemp -d)"
mkdir -p "$tmp/src"
echo one > "$tmp/src/a.txt"
cat > "$tmp/wire.toml" <<'TOML'
[recipe.slow]
in = ["src/*.txt"]
out = ["build/a.txt"]
shell = true
run = "mkdir -p build && sleep 2 && cp src/a.txt build/a.txt"
TOML
(cd "$tmp" && exec "$wire" --watch slow > "$tmp/watch.log" 2>&1) &
watch_pid=$!
sleep 1
echo two > "$tmp/src/a.txt"
for _ in $(seq 1 40); do
  [[ "$(cat "$tmp/build/a.txt" 2>/dev/null)" == "two" ]] && break
  sleep 0.25
done
kill -INT "$watch_pid" 2>/dev/null || true
wait "$watch_pid" 2>/dev/null || true
if [[ "$(cat "$tmp/build/a.txt" 2>/dev/null)" == "two" ]] && grep -qF "during the build" "$tmp/watch.log"; then
  echo "ok   --watch rebuilds after a save during a build"
else
  echo "FAIL --watch rebuilds after a save during a build"; sed 's/^/    /' "$tmp/watch.log"; fail=1
fi
rm -rf "$tmp"

# --watch while idle: the OS watcher (and --poll) see a save and rebuild.
for mode in events poll; do
  tmp="$(mktemp -d)"
  mkdir -p "$tmp/src"
  echo one > "$tmp/src/a.txt"
  cat > "$tmp/wire.toml" <<'TOML'
[recipe.copy]
in = ["src/*.txt"]
out = ["build/a.txt"]
shell = true
run = "mkdir -p build && cp src/a.txt build/a.txt"
TOML
  flags=(--watch)
  [[ "$mode" == poll ]] && flags+=(--poll)
  (cd "$tmp" && exec "$wire" "${flags[@]}" copy > "$tmp/watch.log" 2>&1) &
  watch_pid=$!
  for _ in $(seq 1 40); do
    grep -qF "watching for changes" "$tmp/watch.log" 2>/dev/null && break
    sleep 0.25
  done
  echo two > "$tmp/src/a.txt"
  for _ in $(seq 1 40); do
    [[ "$(cat "$tmp/build/a.txt" 2>/dev/null)" == "two" ]] && break
    sleep 0.25
  done
  kill -INT "$watch_pid" 2>/dev/null || true
  wait "$watch_pid" 2>/dev/null || true
  if [[ "$(cat "$tmp/build/a.txt" 2>/dev/null)" == "two" ]] && ! grep -qF "checking every 500 ms" "$tmp/watch.log"; then
    echo "ok   --watch ($mode) rebuilds after a save"
  else
    echo "FAIL --watch ($mode) rebuilds after a save"; sed 's/^/    /' "$tmp/watch.log"; fail=1
  fi
  rm -rf "$tmp"
done

# coil.* steps, with the spool that has `spool flags`.
spool_bin="${SPOOL:-spool}"
tmp="$(mktemp -d)"
if (cd "$tmp" && "$spool_bin" new app --no-git >/dev/null 2>&1 && cd app && "$spool_bin" flags --json >/dev/null 2>&1); then
  cd "$tmp/app"
  cat > wire.toml <<'TOML'
[wire]
default = "all"

[recipe.app]
use = "coil.exe"
entry = "src/main.coil"

[recipe.tests]
use = "coil.test"

[recipe.all]
needs = ["app", "tests"]
TOML
  SPOOL="$spool_bin" check "coil.exe and coil.test build" 0 "3 ran" --
  [[ -x target/app ]] && echo "ok   coil.exe wrote target/app" || { echo "FAIL coil.exe wrote target/app"; fail=1; }
  SPOOL="$spool_bin" check "and are cached" 0 "nothing to do" --
  echo "// touched" >> src/main.coil
  SPOOL="$spool_bin" check "a source change rebuilds" 0 "input changed: src/main.coil" -- --why app
  mv wire.toml wire.toml.mine
  check "--init writes a wire.toml from coil.toml" 0 "wrote wire.toml" -- --init
  SPOOL="$spool_bin" check "and it builds" 0 "[3/3] all" --
  cd "$root"
else
  echo "skip coil.* steps: $spool_bin has no \`spool flags\` yet"
fi
rm -rf "$tmp"

exit "$fail"
