#!/bin/bash
# Builds and runs the tests for the phone shell commands (ADBFinder/ADBShell.m).
# No phone is needed: the commands run in /bin/sh inside a scratch folder.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mktemp -d -t adbfinder-tests)"
trap 'rm -rf "$OUT"' EXIT

xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation \
  "$ROOT/ADBFinder/ADBShell.m" "$ROOT/tests/shell_tests.m" -o "$OUT/shell_tests"
"$OUT/shell_tests"
