#!/bin/bash
# Keeps the full build log in a file and shows what matters. The caller's exit code is xcodebuild's.
tee -a xcodebuild.log | grep -E --line-buffered "error:|warning: (unused|var)|\*\* |Test (Case|Suite).*(passed|failed)|Undefined|ld: |BUILD|PhaseScript.*Rust" | grep -v "^ld: warning"
exit 0
