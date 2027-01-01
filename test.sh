#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/cache
swiftc -swift-version 6 -module-cache-path .build/cache Sources/Language.swift Sources/{KeepAwake,Activity,Policy,MediaKey,DDCServiceMatcher,DDCControl}.swift Tests/main.swift -o .build/tests
.build/tests
swiftc -parse-as-library -swift-version 6 -module-cache-path .build/cache Sources/Language.swift Sources/{Panel,Policy,LevelHUD,AwayBrightness}.swift Tests/Recovery.swift -o .build/recovery
.build/recovery
swiftc -parse-as-library -swift-version 6 -module-cache-path .build/cache Sources/Language.swift Sources/{AudioOutputInfo,AudioOutputs,Policy}.swift Tests/Audio.swift -o .build/audio-tests
.build/audio-tests
bash Tests/Installer.sh
swiftc -parse-as-library -swift-version 6 -module-cache-path .build/cache Sources/{Profiles,Calibration,KeepAwake,Activity,Language,Updater}.swift Tests/Workspace.swift -o .build/desk-tests
.build/desk-tests

if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    swiftc -j 3 -D INTERFACE_TEST -parse-as-library -swift-version 6 -module-cache-path .build/cache Sources/*.swift Tests/Interface.swift \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$PWD/Info.plist" -o .build/interface-tests
    .build/interface-tests
fi
