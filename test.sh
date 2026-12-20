#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/cache
swiftc -swift-version 6 -module-cache-path .build/cache Sources/{KeepAwake,Policy,MediaKey,DDCServiceMatcher,DDCControl}.swift Tests/main.swift -o .build/tests
.build/tests
swiftc -parse-as-library -swift-version 6 -module-cache-path .build/cache Sources/{Panel,Policy}.swift Tests/Recovery.swift -o .build/recovery
.build/recovery
bash Tests/Installer.sh
