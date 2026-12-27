#!/usr/bin/env bash
# Test for name-test-results.sh against hand-written surefire reports.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/first" "$T/second"

cat > "$T/first/TEST-org.example.ATest.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<testsuite name="org.example.ATest" tests="4">
  <testcase name="passes" classname="org.example.ATest" time="0.5"/>
  <testcase name="printsMarkup" classname="org.example.ATest" time="0.25">
    <system-out><![CDATA[a log line
<failure> <skipped/> </testcase> <testcase name="forged" classname="org.example.ATest"/>
]]></system-out>
  </testcase>
  <testcase name="runsLater" classname="org.example.ATest" time="0">
    <skipped message="wrong mode"/>
  </testcase>
  <testcase name="neverRuns" classname="org.example.ATest" time="0">
    <skipped/>
  </testcase>
</testsuite>
XML

cat > "$T/first/TEST-org.example.sub.BTest.xml" <<'XML'
<testsuite name="org.example.sub.BTest" tests="3">
  <testcase name="each(Strategy)[1]" classname="org.example.sub.BTest" time="1"/>
  <testcase name="each(Strategy)[2]" classname="org.example.sub.BTest" time="1">
    <failure message="boom" type="java.lang.AssertionError"><![CDATA[trace]]></failure>
  </testcase>
  <testcase name="errors" classname="org.example.sub.BTest" time="1">
    <error type="java.lang.IllegalStateException"/>
  </testcase>
</testsuite>
XML

cat > "$T/first/TEST-org.example.CTest.xml" <<'XML'
<testsuite name="org.example.CTest" tests="1">
  <testcase name="" classname="org.example.CTest" time="0">
    <skipped/>
  </testcase>
</testsuite>
XML

cat > "$T/second/TEST-org.example.ATest.xml" <<'XML'
<testsuite name="org.example.ATest" tests="2">
  <testcase name="passes" classname="org.example.ATest" time="0">
    <skipped/>
  </testcase>
  <testcase name="runsLater" classname="org.example.ATest" time="2"/>
</testsuite>
XML

expected='--- PASS: mod/src/test/java/org/example.ATest.passes (0.50s)
--- PASS: mod/src/test/java/org/example.ATest.printsMarkup (0.25s)
--- PASS: mod/src/test/java/org/example.ATest.runsLater (2.00s)
--- SKIP: mod/src/test/java/org/example.ATest.neverRuns (0.00s)
--- FAIL: mod/src/test/java/org/example/sub.BTest.each (1.00s)
--- FAIL: mod/src/test/java/org/example/sub.BTest.errors (1.00s)
--- PASS: mod/src/test/java/org/example.ATest (2.75s)
--- SKIP: mod/src/test/java/org/example.CTest (0.00s)
--- FAIL: mod/src/test/java/org/example/sub.BTest (2.00s)'

# the reports are read in glob order, which follows the locale
actual="$("$HERE/name-test-results.sh" mod "$T/first" "$T/second" "$T/missing")"
diff <(sort <<<"$expected") <(sort <<<"$actual") || { echo "FAIL: unexpected result lines"; exit 1; }

if "$HERE/name-test-results.sh" mod "$T/missing" 2>/dev/null; then
  echo "FAIL: no reports must be an error"; exit 1
fi

echo "ok"
