#!/bin/zsh
# Tests Orbit in the simulator against the real Orbit Desk and stand-ins for the AIs.
#   ios/Tools/integration_tests.sh "iPhone 17"
set -e
cd "${0:A:h}/.."
work=$(mktemp -d)
trap 'kill $servers 2>/dev/null; rm -rf "$work"' EXIT

# Its name and other words, spoken by this Mac (made here, not stored in the project)
for line in "orbit:Hey Orbit" "orby:Hey Orby" "other:Could you pass me the coffee and the newspaper please"; do
  say -v Samantha -o "$work/${line%%:*}.wav" --data-format=LEI16@16000 "${line#*:}"
done

uv run --quiet --python 3.12 --with-requirements ../desk/requirements.txt --with websockets --with cryptography python Tools/test_servers.py > "$work/servers.log" 2>&1 &
servers=$!
for i in {1..60}; do grep -q ready "$work/servers.log" && break; sleep 0.5; done
grep -q ready "$work/servers.log" || { cat "$work/servers.log"; exit 1; }

TEST_RUNNER_ORBIT_INTEGRATION="$work" xcodebuild ${ORBIT_TEST_ACTION:-test} -project Orbit.xcodeproj -scheme Orbit \
  -destination "platform=iOS Simulator,${ORBIT_DESTINATION:-name=${1:-iPhone 17}}" ${=ORBIT_XCODE_ARGS} \
  -collect-test-diagnostics never -only-testing:OrbitTests/IntegrationTests > "$work/tests.log" 2>&1 &
tests=$!
# The tests take seconds, but xcodebuild sometimes never ends after a failure
( while kill -0 $tests 2>/dev/null; do
    grep -q "Test run with .* \(passed\|failed\)" "$work/tests.log" && { sleep 20; kill $tests 2>/dev/null; break; }
    sleep 1
  done ) &
wait $tests || true
grep -q "Test run with .* passed" "$work/tests.log" && ok=1 || ok=0
grep -E "✔|✘|error:|\*\* " "$work/tests.log" | grep -v "Sandbox" | cut -c1-300 || true
grep -E "Error|Traceback|assert" -A4 "$work/servers.log" || true
[ $ok = 1 ]
