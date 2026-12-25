#!/bin/bash
# 本機唯讀檢測，不收集序號、帳號、網路位址、照片、密碼或完整硬體報告。
set -u
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS required'; exit 1; }
printf 'OS: '; sw_vers -productVersion
printf 'Architecture: '; uname -m
printf 'CPU: '; sysctl -n machdep.cpu.brand_string 2>/dev/null || true
printf 'Battery: '; pmset -g batt | sed -E 's/\(id=[0-9]+\)//g'
printf 'Application: '
if [[ -d /Applications/LegacyIsland.app ]]; then
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/LegacyIsland.app/Contents/Info.plist
    codesign --verify --deep --strict /Applications/LegacyIsland.app && echo 'Signature verification: OK'
    file /Applications/LegacyIsland.app/Contents/MacOS/LegacyIsland
else
    echo 'Not installed in /Applications'
fi
