#!/usr/bin/env bash
# Prints one result line per test, and one per test class, from surefire XML reports, each
# named by its source directory, class and method:
#
#   --- PASS: model/redis/src/test/java/org/example.SomeTest.someMethod (0.10s)
#   --- PASS: model/redis/src/test/java/org/example.SomeTest (0.10s)
#
# A test that ran in more than one report directory gets one line: FAIL if it failed in any,
# else PASS if it passed in any, else SKIP. A class passes when none of its tests failed and
# at least one passed. Directories that do not exist are ignored; finding no test is an error.
#
#   ./scripts/name-test-results.sh <module> <report-dir>...
set -euo pipefail

module="$1"
shift

reports=()
for dir in "$@"; do
  for report in "$dir"/TEST-*.xml; do
    if [ -f "$report" ]; then reports+=("$report"); fi
  done
done
if [ "${#reports[@]}" -eq 0 ]; then
  echo "no test reports in: $*" >&2
  exit 1
fi

awk -v module="$module" '
  function attribute(line, key) {
    if (!match(line, " " key "=\"[^\"]*\"")) return ""
    return substr(line, RSTART + length(key) + 3, RLENGTH - length(key) - 4)
  }
  function record(    id) {
    sub(/[({\[ ].*/, "", method)
    if (method == class) method = ""
    id = class SUBSEP method
    if (!(id in result)) { order[++count] = id; result[id] = "SKIP" }
    if (status == "FAIL" || (status == "PASS" && result[id] == "SKIP")) result[id] = status
    if (status != "SKIP") seconds[id] = time
    open = 0
  }
  function label(class,    path, parts, n, i) {
    n = split(class, parts, ".")
    path = module "/src/test/java"
    for (i = 1; i < n; i++) path = path "/" parts[i]
    return path "." parts[n]
  }
  FNR == 1 { open = 0; cdata = 0 }
  {
    # Captured output is free text, so drop CDATA sections before looking for elements.
    line = $0
    text = ""
    while (line != "") {
      if (cdata) {
        end = index(line, "]]>")
        if (!end) break
        line = substr(line, end + 3)
        cdata = 0
      } else {
        start = index(line, "<![CDATA[")
        if (!start) { text = text line; break }
        text = text substr(line, 1, start - 1)
        line = substr(line, start + 9)
        cdata = 1
      }
    }
  }
  text ~ /<testcase / {
    method = attribute(text, "name")
    class = attribute(text, "classname")
    time = attribute(text, "time") + 0
    status = "PASS"
    open = 1
    if (text ~ /\/>[[:space:]]*$/ && text !~ /<(failure|error|skipped)[ \/>]/) { record(); next }
  }
  open && text ~ /<(failure|error)[ \/>]/ { status = "FAIL" }
  open && text ~ /<skipped[ \/>]/ { status = "SKIP" }
  open && text ~ /<\/testcase>/ { record() }
  END {
    if (!count) { print "no test cases in the reports" > "/dev/stderr"; exit 1 }
    for (i = 1; i <= count; i++) {
      split(order[i], key, SUBSEP)
      class = key[1]
      if (!(class in total)) { classes[++classCount] = class; total[class] = 0 }
      if (result[order[i]] == "PASS") passed[class]++
      if (result[order[i]] == "FAIL") failed[class]++
      total[class] += seconds[order[i]]
      if (key[2] != "") printf "--- %s: %s.%s (%.2fs)\n", result[order[i]], label(class), key[2], seconds[order[i]]
    }
    for (i = 1; i <= classCount; i++) {
      class = classes[i]
      verdict = failed[class] ? "FAIL" : passed[class] ? "PASS" : "SKIP"
      printf "--- %s: %s (%.2fs)\n", verdict, label(class), total[class]
    }
  }
' "${reports[@]}"
