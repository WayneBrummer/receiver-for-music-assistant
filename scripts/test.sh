#!/bin/zsh
# Run the test suite. The Command Line Tools ship the Swift Testing macro plugin
# outside the default search path, so point the compiler at it.
set -euo pipefail
cd "${0:A:h}/.."
plugins=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [[ -d $plugins ]]; then
    swift test -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
else
    swift test "$@"
fi
