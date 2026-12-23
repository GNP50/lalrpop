# upstream-sync config for GNP50/lalrpop
UPSTREAM_URL=https://github.com/lalrpop/lalrpop
MIRROR_BRANCH=master
MIRROR_UPSTREAM=master
# faster-lane-table is the branch Pangolin uses.
BRANCHES=(faster-lane-table:master smaller-parsers:master)
MAX_TRIES=4

test_cmd() {
  cargo build --bin lalrpop --features pico-args
  cargo test --workspace
}

# Pangolin (depugscompany/pangolin) must still build and pass its grammar
# tests with this branch. Needs the PANGOLIN_TOKEN secret; skipped without it.
PANGOLIN_DIR="${RUNNER_TEMP:-/tmp}/pangolin"
pangolin_checkout() {
  if [[ ! -d "$PANGOLIN_DIR/.git" ]]; then
    [[ -n "${PANGOLIN_TOKEN:-}" ]] || return 1
    git clone -q --depth 1 "https://x-access-token:${PANGOLIN_TOKEN}@github.com/depugscompany/pangolin" "$PANGOLIN_DIR"
  fi
  git -C "$PANGOLIN_DIR" checkout -q -- .
  # Point Pangolin's lalrpop dependencies at this checkout instead of a pinned rev.
  sed -i -E \
    -e "s#^(lalrpop-util = \{) *git = \"https://github.com/GNP50/lalrpop\", rev = \"[0-9a-f]+\", version = \"[^\"]+\"#\1 path = \"$WS/lalrpop-util\"#" \
    -e "s#^(lalrpop = \{) *git = \"https://github.com/GNP50/lalrpop\", rev = \"[0-9a-f]+\", version = \"[^\"]+\"#\1 path = \"$WS/lalrpop\"#" \
    "$PANGOLIN_DIR/pangolin-lang/Cargo.toml"
  [[ $(grep -c "path = \"$WS/lalrpop" "$PANGOLIN_DIR/pangolin-lang/Cargo.toml") -ge 2 ]] || {
    echo "could not point pangolin-lang at this lalrpop checkout (Cargo.toml changed?)"; return 2; }
}
consumer_check() {
  pangolin_checkout || { rc=$?; [[ $rc == 1 ]] && { echo "PANGOLIN_TOKEN not set, Pangolin check skipped"; return 0; }; return 1; }
  # Separate target dir inside ours, so the CI cache keeps it between runs.
  (cd "$PANGOLIN_DIR" && CARGO_TARGET_DIR="$WS/target/consumer-pangolin" cargo test -p pangolin-lang)
}

# Pierluigi's work on this fork is about lalrpop speed and parser size, so
# both are gated: a grammar must not take longer to process, and the
# generated parser must not get bigger.
METRICS=(lrgrammar_time lrgrammar_size pascal_time pascal_size pangolin_time pangolin_size)
METRIC_TOLERANCE=1            # sizes: the generated parser may grow at most 1%
METRIC_RUNS=5
# Times: at most 10% slower, and differences under 50 ms are runner noise.
for _m in lrgrammar_time pascal_time pangolin_time; do
  declare "METRIC_TOLERANCE_$_m=10" "METRIC_MIN_DELTA_$_m=0.05"
done
OUT="${RUNNER_TEMP:-/tmp}/lalrpop-metric-out"
metrics_prepare() {
  cargo build --release --bin lalrpop --features pico-args >&2
  pangolin_checkout >/dev/null 2>&1 || true
}
gen() { # $1 grammar -> generates into $OUT, prints seconds
  rm -rf "$OUT"; mkdir -p "$OUT"
  local t0 t1
  t0=$(date +%s.%N)
  "$WS/target/release/lalrpop" --force --no-whitespace --out-dir "$OUT" "$1" >&2
  t1=$(date +%s.%N)
  awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f\n", b-a}'
}
size_of() { gen "$1" >/dev/null; find "$OUT" -name '*.rs' -exec cat {} + | wc -c; }
pangolin_grammar() { [[ -f "$PANGOLIN_DIR/pangolin-lang/src/grammar.lalrpop" ]] && echo "$PANGOLIN_DIR/pangolin-lang/src/grammar.lalrpop"; }
metric_lrgrammar_time() { gen "$WS/lalrpop/src/parser/lrgrammar.lalrpop"; }
metric_lrgrammar_size() { size_of "$WS/lalrpop/src/parser/lrgrammar.lalrpop"; }
metric_pascal_time()    { gen "$WS/doc/pascal/lalrpop/src/pascal.lalrpop"; }
metric_pascal_size()    { size_of "$WS/doc/pascal/lalrpop/src/pascal.lalrpop"; }
metric_pangolin_time()  { local g; g=$(pangolin_grammar) || { echo 0; return; }; gen "$g"; }
metric_pangolin_size()  { local g; g=$(pangolin_grammar) || { echo 0; return; }; size_of "$g"; }
