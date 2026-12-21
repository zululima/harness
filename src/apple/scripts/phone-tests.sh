#!/bin/sh
# Runs the iPhone app's window tests in a simulator, with no window: starts a test copy of the
# service on a data folder of its own, makes the chat the tests look for, runs the tests, then
# deletes the test chats and stops that copy.
#   scripts/phone-tests.sh <simulator name or UDID> [folder for pictures] [xcodebuild options]
# One test runs a real chat on the Claude plan, on the model haiku at low effort.
set -eu
[ $# -ge 1 ] || { echo "usage: $0 <simulator name or UDID> [folder for pictures]" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 1
harnessd=../daemon/target/debug/harnessd
[ -x "$harnessd" ] || { echo "build the service first: cargo build in src/daemon" >&2; exit 1; }
case $1 in
  *-*-*-*-*) destination="platform=iOS Simulator,id=$1" ;;
  *) destination="platform=iOS Simulator,name=$1" ;;
esac

data=$(mktemp -d "${TMPDIR:-/tmp}/harness-phone.XXXXXX")
mkdir "$data/work-phone"
HARNESS_DATA_DIR=$data HARNESS_PORT=0 "$harnessd" serve 2>"$data/serve.log" &
service=$!
finish() {
  if [ -f "$data/daemon.json" ]; then
    ids=$(printf '{"id":1,"op":"list"}\nsleep 1\n' | HARNESS_DATA_DIR=$data "$harnessd" client 2>/dev/null \
      | grep '"reply":1' | grep -o '"id":"[^"]*"' | cut -d'"' -f4 || true)
    for id in $ids; do
      printf '{"id":1,"op":"delete","session":"%s"}\nsleep 1\n' "$id" | HARNESS_DATA_DIR=$data "$harnessd" client >/dev/null 2>&1 || true
    done
  fi
  kill "$service" 2>/dev/null || true
  wait "$service" 2>/dev/null || true
  echo "the service's log and the files the chat wrote: $data"
}
trap finish EXIT
tries=0
until [ -f "$data/daemon.json" ]; do
  tries=$((tries + 1))
  [ "$tries" -le 50 ] || { echo "the test copy of the service did not start: $data/serve.log" >&2; exit 1; }
  sleep 0.2
done
printf '{"id":1,"op":"create","cwd":"%s","title":"seed"}\nsleep 1\n' "$data/work-phone" \
  | HARNESS_DATA_DIR=$data "$harnessd" client >/dev/null

export TEST_RUNNER_HARNESS_TEST_DATA=$data
shift
if [ $# -ge 1 ]; then
  mkdir -p "$1"
  export TEST_RUNNER_HARNESS_TEST_SHOTS=$1
  shift
fi
xcodebuild -project Harness.xcodeproj -scheme HarnessPhone -destination "$destination" \
  -derivedDataPath build "$@" test
