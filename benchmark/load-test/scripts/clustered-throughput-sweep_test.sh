#!/usr/bin/env bash
# Exercise project selection, port discovery and cleanup without starting containers.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/load-test/scripts"
cp "$HERE/clustered-throughput-sweep.sh" "$T/load-test/scripts/"
export PATH="$T/bin:$PATH" CALLS="$T/calls"
sleep() { :; }
export -f sleep

cat > "$T/bin/docker" <<'SH'
#!/usr/bin/env bash
set -eu
[ "$1" = compose ] && [ "$2" = -p ] && [ "$4" = -f ] || exit 1
project="$3"
case "$5" in
  */A3-ispn-3pod.yml) base=bench-a3-ispn-3pod; port=32783 ;;
  */B3-redis-3pod.yml) base=bench-b3-redis-3pod; port=32784 ;;
  *) exit 1 ;;
esac
[ "$project" = "$base${BENCHMARK_PROJECT_SUFFIX:+-$BENCHMARK_PROJECT_SUFFIX}" ] || exit 1
echo "$project $6" >> "$CALLS"
if [ -n "${BENCHMARK_PROJECT_SUFFIX:-}" ]; then
  [ "$BENCHMARK_LB_BIND" = 127.0.0.1::80 ] && [ "$BENCHMARK_HOSTNAME" = 0.0.0.0 ] || exit 1
fi
case "$6" in
  port) [ "$*" = "compose -p $project -f $5 port nginx 80" ] && echo "${TEST_BINDING-127.0.0.1:$port}" ;;
  logs) echo 'ISPN000094: Received new cluster view (3) [a, b, c]' ;;
esac
SH

cat > "$T/bin/curl" <<'SH'
#!/usr/bin/env bash
echo "${*: -1}" >> "$CALLS"
SH

cat > "$T/kcb-run.sh" <<'SH'
#!/usr/bin/env bash
echo "load $2" >> "$CALLS"
SH
chmod +x "$T/bin/docker" "$T/bin/curl" "$T/kcb-run.sh"

sweep="$T/load-test/scripts/clustered-throughput-sweep.sh"
assert_called() {
  grep -Fxq "$1" "$CALLS" || { echo "FAIL: missing call: $1"; exit 1; }
}

for attempt in 1 2; do
  : > "$CALLS"
  BENCHMARK_PROJECT_SUFFIX="123-$attempt" bash "$sweep" "20" 1 >/dev/null
  assert_called "bench-a3-ispn-3pod-123-$attempt logs"
  assert_called "bench-b3-redis-3pod-123-$attempt port"
  assert_called "http://localhost:32783/realms/master"
  assert_called "http://localhost:32784/realms/master"
  assert_called "load 32783"
  assert_called "load 32784"
  [ "$(tail -1 "$CALLS")" = "bench-b3-redis-3pod-123-$attempt down" ] ||
    { echo "FAIL: benchmark stack was not cleaned up"; exit 1; }
done

: > "$CALLS"
BENCHMARK_PROJECT_SUFFIX= bash "$sweep" "20" 1 >/dev/null
assert_called "load 18083"
assert_called "load 18084"

: > "$CALLS"
if BENCHMARK_PROJECT_SUFFIX=123-3 TEST_BINDING= bash "$sweep" "20" 1 >/dev/null; then
  echo "FAIL: sweep accepted a missing port binding"
  exit 1
fi
[ "$(tail -1 "$CALLS")" = "bench-a3-ispn-3pod-123-3 down" ] ||
  { echo "FAIL: stack was not cleaned up after port discovery failed"; exit 1; }

echo "ok"
