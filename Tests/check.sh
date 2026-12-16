#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for file in Web/*.js; do node --check "$file"; done
node --test Tests/*.cjs
./build.sh
clang++ -std=c++17 -O3 -IVoice Tests/VocalSweep.cpp -o build/VocalSweep
build/VocalSweep
swiftc -parse-as-library -swift-version 5 -import-objc-header Voice/Vocal.h build/Vocal.o -lc++ Tests/VoiceCheck.swift -o build/VoiceCheck
build/VoiceCheck
"build/TEMPU.app/Contents/MacOS/TEMPU" --check "$@"
