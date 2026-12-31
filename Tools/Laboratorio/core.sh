#!/usr/bin/env bash
# Las pruebas de lógica, en Linux, sin esperar a la Mac.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
sudo apt-get update -qq && sudo apt-get install -y -qq libsqlite3-dev > /dev/null
swift test 2>&1 | grep -vE "^Test Case .*(started|passed)|^\[|^Test Suite .*(started|passed)" | grep -E "error|warning: var|failed|Executed|Compiling|XCTAssert" | cut -c1-400
exit "${PIPESTATUS[0]}"
