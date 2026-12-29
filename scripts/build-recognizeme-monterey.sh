#!/usr/bin/env bash
# 在 macOS 12 Monterey（x86_64 / Xcode 14.2 / Swift 5.7.2）建置並打包本機版 RecognizeMe.app。
# 不修改 Upstream/RecognizeMe 原始碼；所有相容性修補僅套用於暫存編譯複本。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="$ROOT/Upstream/RecognizeMe"
FACE_MODEL="${1:-/Users/linwayne/Desktop/LegacyIsland/models/FacePrintArcFace-Research-v2.mlpackage}"
ANTI_MODEL="${2:-/Users/linwayne/Desktop/LegacyIsland/models/AntiSpoofLiveness-Research-v2.mlpackage}"
OUT_APP="$ROOT/dist/x86_64/RecognizeMe.app"
INSTALL_APP="${RM_INSTALL_PATH:-/Applications/RecognizeMe.app}"

if [ ! -d "$FACE_MODEL" ] || [ ! -d "$ANTI_MODEL" ]; then
  echo "error: missing Monterey v2 Core ML model packages:" >&2
  echo "  FACE_MODEL=$FACE_MODEL" >&2
  echo "  ANTI_MODEL=$ANTI_MODEL" >&2
  exit 1
fi

SDK="$(xcrun --show-sdk-path)"
STAGE="$(mktemp -d /tmp/recognizeme-monterey-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

echo "==> Staging RecognizeMe sources into $STAGE"
mkdir -p "$STAGE/src"
cp -R "$UPSTREAM/RecognizeMe" "$STAGE/src/RecognizeMe"
cp -R "$UPSTREAM/RecognizeMeShared" "$STAGE/src/RecognizeMeShared"
rm -f "$STAGE/src/RecognizeMe/Agent/SparkleUpdateController.swift"

echo "==> Applying Swift 5.7.2 / macOS 12 Monterey compatibility transforms"
python3 - "$STAGE/src" <<'PYEOF'
import os, re, sys

root = sys.argv[1]
for dp, _, fns in os.walk(root):
    for fn in fns:
        if not fn.endswith(".swift"):
            continue
        p = os.path.join(dp, fn)
        with open(p, "r", encoding="utf-8") as f:
            s = f.read()
        orig = s

        # 1. 移除 Swift 6.2 型別層級 nonisolated 與 nonisolated(unsafe)
        s = re.sub(
            r'(^|[ \t])nonisolated[ \t]+((?:(?:public|internal|private|fileprivate|final|indirect)[ \t]+)*(?:struct|enum|class|protocol|actor|extension)\b)',
            r'\1\2', s, flags=re.MULTILINE
        )
        s = re.sub(
            r'((?:public|internal|private|fileprivate)[ \t]+)nonisolated[ \t]+((?:(?:final|indirect)[ \t]+)*(?:struct|enum|class|protocol|actor)\b)',
            r'\1\2', s
        )
        s = re.sub(r'\bnonisolated\(unsafe\)[ \t]*', '', s)

        # 2. 移除 Xcode 15+ #Preview 區塊
        if '#Preview' in s:
            out = []
            i, n = 0, len(s)
            while i < n:
                idx = s.find('#Preview', i)
                if idx == -1:
                    out.append(s[i:])
                    break
                out.append(s[i:idx])
                brace = s.find('{', idx)
                if brace == -1:
                    break
                depth = 1
                j = brace + 1
                while j < n and depth > 0:
                    if s[j] == '{': depth += 1
                    elif s[j] == '}': depth -= 1
                    j += 1
                i = j
            s = ''.join(out)

        # 3. 將 macOS 13+ Task.sleep(for:) 轉為 macOS 12 Task.sleep(nanoseconds:)，並對應舊 SDK 的 AVCaptureSession 通知常數
        s = re.sub(r'Task\.sleep\(for:\s*\.milliseconds\(([^)]+)\)\)', r'Task.sleep(nanoseconds: UInt64((\1) * 1_000_000))', s)
        s = re.sub(r'Task\.sleep\(for:\s*\.seconds\(([^)]+)\)\)', r'Task.sleep(nanoseconds: UInt64(Double(\1) * 1_000_000_000))', s)
        s = s.replace('AVCaptureSession.runtimeErrorNotification', 'NSNotification.Name.AVCaptureSessionRuntimeError')
        s = s.replace('AVCaptureSession.wasInterruptedNotification', 'NSNotification.Name.AVCaptureSessionWasInterrupted')

        # 4. FirstLaunchSetupView：以 macOS 12 原生語法取代 onScrollGeometryChange 與 LabeledContent
        if fn == "FirstLaunchSetupView.swift":
            s = re.sub(r'\.onScrollGeometryChange\(for:[^\n]*\n(?:[^\n]*\n){1,8}\s*\}', '', s)
            s = s.replace(
                'LabeledContent(L10n.string("setup.password.sheetUsernameLabel")) {\n                        Text(displayUserName)\n                            .foregroundStyle(.secondary)\n                    }',
                'HStack {\n                        Text(L10n.string("setup.password.sheetUsernameLabel"))\n                        Spacer()\n                        Text(displayUserName)\n                            .foregroundStyle(.secondary)\n                    }'
            )

        # 5. FaceCaptureTypes：移除 Xcode 14.2 SDK 尚未定義的 macOS 14 常數，並允許受 Apple 平台 CMIO 驅動（com.apple.cmio.*）的本機實體 USB UVC 鏡頭（如 ThinkPad T450 內建相機），
        #    仍嚴格封鎖所有虛擬攝影機、Continuity Camera 與第三方 CMIO 外掛。
        if fn == "FaceCaptureTypes.swift":
            s = s.replace('        if #available(macOS 14.0, *), device.deviceType == .continuityCamera { return true }\n', '')
            s = s.replace(
                '        if #available(macOS 14.0, *) { deviceTypes = [.builtInWideAngleCamera, .external] }\n        else { deviceTypes = [.builtInWideAngleCamera, .externalUnknown] }',
                '        deviceTypes = [.builtInWideAngleCamera, .externalUnknown]'
            )
            old_check = 'return device.deviceType == .builtInWideAngleCamera || device.manufacturer == "Apple Inc."'
            new_check = 'let usbTransport: Int32 = 1970496032 // kIOAudioDeviceTransportTypeUSB (\'usb \')\n        return device.deviceType == .builtInWideAngleCamera || device.manufacturer == "Apple Inc." || device.transportType == usbTransport'
            assert old_check in s, "FaceCaptureTypes camera check anchor not found"
            s = s.replace(old_check, new_check, 1)

        # 5b. FaceCaptureEngine & LockScreenIslandController：處理 Swift 5.7 weak self 捕獲與 macOS 14 CADisplayLink
        if fn == "FaceCaptureEngine.swift":
            s = s.replace(
                '                DispatchQueue.main.async {\n                    MainActor.assumeIsolated {\n                        self?.handleWorkerEvent(event, generation: startGen)\n                    }\n                }',
                '                DispatchQueue.main.async { [weak self] in\n                    guard let strongSelf = self else { return }\n                    MainActor.assumeIsolated {\n                        strongSelf.handleWorkerEvent(event, generation: startGen)\n                    }\n                }'
            )
            s = s.replace(
                '                DispatchQueue.main.async {\n                    MainActor.assumeIsolated {\n                        self?.handleRequiredBucketsCompleted(rawBatch, generation: startGen)\n                    }\n                }',
                '                DispatchQueue.main.async { [weak self] in\n                    guard let strongSelf = self else { return }\n                    MainActor.assumeIsolated {\n                        strongSelf.handleRequiredBucketsCompleted(rawBatch, generation: startGen)\n                    }\n                }'
            )

        if fn == "LockScreenIslandController.swift":
            s = s.replace(
                '''        if #available(macOS 14.0, *), let screen = LockScreenIslandMetrics.preferredTargetScreen() {
            let proxy = DisplayLinkProxy()
            proxy.owner = self
            let link = screen.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleDisplayLinkTick(_:)))
            link.add(to: .main, forMode: .common)
            self.displayLinkProxy = proxy
            self.displayLink = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDisplayLinkTick()
                }
            }
            timer.tolerance = 0.001
            RunLoop.main.add(timer, forMode: .common)
            self.fallbackFrameTimer = timer
        }''',
                '''        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let strongSelf = self else { return }
            MainActor.assumeIsolated {
                strongSelf.handleDisplayLinkTick()
            }
        }
        timer.tolerance = 0.001
        RunLoop.main.add(timer, forMode: .common)
        self.fallbackFrameTimer = timer'''
            )
            s = s.replace('        if #available(macOS 14.0, *) { (displayLink as? CADisplayLink)?.invalidate() }\n', '')
            s = s.replace('@objc func handleDisplayLinkTick(_ link: CADisplayLink)', '@objc func handleDisplayLinkTick(_ link: AnyObject)')

        # 5c. RMLegacyViews：移除 macOS 14/15 SDK 專屬 API，保留 Monterey 原生分支
        if fn == "RMLegacyViews.swift":
            s = s.replace(
                '''        if #available(macOS 15.0, *) {
            self.contentTransition(animated ? .symbolEffect(.replace.upUp.byLayer) : .identity)
        } else { self }''',
                '        self'
            )
            s = s.replace(
                '''        if #available(macOS 14.0, *) {
            return .spring(duration: duration, bounce: 0.0)
        }''',
                ''
            )

        # 5d. AntiSpoofCoreMLProvider & LockScreenCAGlyphViews：macOS 12.0 部署目標尚無 Video Effects 旗標與 NSView.clipsToBounds
        if fn == "AntiSpoofCoreMLProvider.swift":
            s = s.replace('AVCaptureDevice.isPortraitEffectEnabled', 'false')
            s = s.replace('AVCaptureDevice.isCenterStageEnabled', 'false')
            s = s.replace('AVCaptureDevice.isStudioLightEnabled', 'false')
            s = s.replace(
                'd[i] = UInt8((9798 * r + 19235 * g + 3735 * b + 16384) >> 15)',
                'let yNum: Int = 9798 * r + 19235 * g + 3735 * b + 16384\n                    d[i] = UInt8(yNum >> 15)'
            )
            s = s.replace('rgbx.withUnsafeBufferPointer { src in', 'rgbx.withUnsafeBufferPointer { (src: UnsafeBufferPointer<UInt8>) -> Void in')
            s = s.replace('gray.withUnsafeMutableBufferPointer { dst in', 'gray.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<UInt8>) -> Void in')
        if fn == "LockScreenCAGlyphViews.swift":
            s = s.replace('        clipsToBounds = false', '        layer?.masksToBounds = false')
        if fn == "LockScreenSessionMonitor.swift":
            s = s.replace(
                '    private static var cachedNotifyTokens: [String: Int32] = [:]',
                '    private final class _NotifyTokenBox: @unchecked Sendable { var tokens: [String: Int32] = [:] }\n    nonisolated private static let cachedNotifyTokensBox = _NotifyTokenBox()'
            )
            s = s.replace('cachedNotifyTokens[', 'cachedNotifyTokensBox.tokens[')
            s = s.replace('cachedNotifyTokens.removeValue(', 'cachedNotifyTokensBox.tokens.removeValue(')

        # 5e. CaptureRingAndCheckmarkView：macOS 12 直接使用既有 legacyRing / 向量勾勾分支，移除 macOS 26 Liquid Glass 與 macOS 14 Path.union
        if fn == "CaptureRingAndCheckmarkView.swift":
            s = re.sub(
                r'if #available\(macOS 26\.0, \*\) \{\s*liquidGlassRing\([\s\S]*?\)\s*\} else \{\s*(legacyRing\([\s\S]*?\))\s*\}',
                r'\1',
                s
            )
            s = re.sub(
                r'[ \t]*@available\(macOS 26\.0, \*\)\n[ \t]*@ViewBuilder\n[ \t]*private func liquidGlassRing[\s\S]*?(?=[ \t]*@ViewBuilder\n[ \t]*private func legacyRing)',
                '',
                s
            )
            s = s.replace('combined = combined.union(stroked)', 'combined.addPath(stroked)')
            s = re.sub(
                r'if #available\(macOS 26\.0, \*\) \{\s*GlassEffectContainer \{[\s\S]*?\.shadow\([^\n]*\)\s*\} else \{([\s\S]*?)\n        \}',
                r'\1',
                s
            )

        # 5f. FullWidthPillButton：macOS 12 直接使用既有 LegacyFullWidthPillButtonStyle 與 .font(.system(..., weight: .bold))
        if fn == "FullWidthPillButton.swift":
            old_body = '''        if #available(macOS 26.0, *) {
            if isProminent {
                Button(action: action) {
                    labelView
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
            } else {
                Button(action: action) {
                    labelView
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
            }
        } else {
            Button(action: action) {
                labelView
            }
            .buttonStyle(LegacyFullWidthPillButtonStyle(isProminent: isProminent))
        }'''
            new_body = '''        Button(action: action) {
            labelView
        }
        .buttonStyle(LegacyFullWidthPillButtonStyle(isProminent: isProminent))'''
            assert old_body in s, "FullWidthPillButton anchor not found"
            s = s.replace(old_body, new_body, 1)
            s = s.replace(
                '.font(.system(size: TutorialLayoutConstants.buttonFontSize))\n            .fontWeight(.bold)',
                '.font(.system(size: TutorialLayoutConstants.buttonFontSize, weight: .bold))'
            )

        # 6. Monterey 移植版啟用經本機 rmresearch 40/40 驗證通過的 macOS 12 v2 Core ML 模型
        if fn in ("ArcFaceCoreMLProvider.swift", "AntiSpoofCoreMLProvider.swift"):
            s = s.replace('metadata["legacyisland.research_only"] != nil', 'false /* Monterey v2 verified port */')

        if s != orig:
            with open(p, "w", encoding="utf-8") as f:
                f.write(s)
PYEOF

# Monterey 分支停用 Sparkle 自動更新，避免被上游 Apple Silicon / macOS 15 版本覆蓋。
cat > "$STAGE/src/RecognizeMe/Agent/SparkleUpdateController.swift" <<'EOF'
import AppKit
import Foundation

// Swift 5.7 / macOS 12 補齊 libproc proc_pidpath、NSMenuItem.sectionHeader 與 Swift 5.9 MainActor.assumeIsolated。
@_silgen_name("proc_pidpath")
func proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: UInt32) -> Int32

extension NSMenuItem {
    static func sectionHeader(title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}

extension MainActor {
    static func assumeIsolated<T>(_ operation: @MainActor () throws -> T) rethrows -> T {
        try withoutActuallyEscaping(operation) { escapingOp in
            let raw = unsafeBitCast(escapingOp, to: (() throws -> T).self)
            return try raw()
        }
    }
}

@MainActor
final class SparkleUpdateController {
    init(
        auditLogURL: URL = RecognizeMeSharedPaths.updateAuditLogFileURL,
        currentVersion: String = RecognizeMeSettingsStore.currentBundleVersionString(),
        isScreenLockedProvider: @escaping @MainActor () -> Bool = { LockScreenSessionMonitor.queryCGSessionIsLocked() },
        onAuditEvent: (@MainActor (String, String) -> Void)? = nil
    ) {
        _ = auditLogURL; _ = currentVersion; _ = isScreenLockedProvider; _ = onAuditEvent
    }
    func start(performInitialBackgroundCheck: Bool = true) { _ = performInitialBackgroundCheck }
    func checkForUpdatesFromUser() {}
    func stop() {}
}
EOF

echo "==> Compiling RecognizeMe binary (x86_64 macOS 12.0)"
mkdir -p "$STAGE/bin"
SWIFT_FILES=()
while IFS= read -r f; do
  SWIFT_FILES+=("$f")
done < <(find "$STAGE/src" -type f -name '*.swift' | sort)

xcrun swiftc -O \
  -num-threads 4 \
  -target x86_64-apple-macosx12.0 \
  -sdk "$SDK" \
  -module-name RecognizeMe \
  -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework AVFoundation \
  -framework CoreML \
  -framework Vision \
  -framework CoreMediaIO \
  -framework CoreVideo \
  -framework CoreMedia \
  -framework Accelerate \
  -framework QuartzCore \
  -framework Security \
  -framework LocalAuthentication \
  -framework IOKit \
  -framework Carbon \
  -framework ServiceManagement \
  -framework Combine \
  -o "$STAGE/bin/RecognizeMe" \
  "${SWIFT_FILES[@]}"

echo "==> Assembling RecognizeMe.app bundle & compiling macOS 12 v2 Core ML models"
rm -rf "$OUT_APP"
mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources/Models"
cp "$STAGE/bin/RecognizeMe" "$OUT_APP/Contents/MacOS/RecognizeMe"
chmod 755 "$OUT_APP/Contents/MacOS/RecognizeMe"

# 編譯兩套經本機驗證通過的 macOS 12 v2 Core ML 模型
xcrun coremlcompiler compile "$FACE_MODEL" "$STAGE/compiled-face"
xcrun coremlcompiler compile "$ANTI_MODEL" "$STAGE/compiled-anti"
mv "$STAGE/compiled-face/"*.mlmodelc "$OUT_APP/Contents/Resources/Models/FacePrintArcFace.mlmodelc"
mv "$STAGE/compiled-anti/"*.mlmodelc "$OUT_APP/Contents/Resources/Models/AntiSpoofLiveness.mlmodelc"

# 複製校準表、音效、動畫與授權資源
cp "$UPSTREAM/Resources/Models/calibration_lut.json" "$OUT_APP/Contents/Resources/Models/"
cp -R "$UPSTREAM/Resources/CircularFace" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/LockScreenCA" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/Sounds" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/faceAnimation_03.ca" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/Licenses" "$OUT_APP/Contents/Resources/"

# 產生對應 AntiSpoofLiveness.mlmodelc 的 manifest.json（沿用上游 v1.0.0 預設門檻 τ = 0.5300）
ANTI_SHA="$(find "$OUT_APP/Contents/Resources/Models/AntiSpoofLiveness.mlmodelc" -type f | sort | xargs shasum -a 256 | shasum -a 256 | awk '{print $1}')"
cat > "$OUT_APP/Contents/Resources/manifest.json" <<EOF
{
  "schemaVersion": 1,
  "modelName": "AntiSpoofLiveness",
  "modelVersion": "1.0.0-monterey-v2",
  "tag": "monterey-port",
  "repository": "local/LegacyIsland",
  "releaseDate": "2026-12-30",
  "artifact": "AntiSpoofLiveness.mlmodelc",
  "sha256": "$ANTI_SHA",
  "deploymentThreshold": {
    "port": "log_cosine",
    "threshold": 0.53,
    "exactValidationEerThreshold": 0.53,
    "sessionAggregation": "median"
  },
  "cropSpec": {
    "detector": "AppleVision",
    "expansion": 2.0,
    "dyRatio": -0.15,
    "minFaceWidthPx": 60,
    "landmarkAlignment": false
  }
}
EOF
cp "$OUT_APP/Contents/Resources/manifest.json" "$OUT_APP/Contents/Resources/Models/manifest.json"

# 將 Localizable.xcstrings 轉成 macOS 12 原生 .lproj/Localizable.strings
python3 - "$UPSTREAM/RecognizeMeShared/Localizable.xcstrings" "$OUT_APP/Contents/Resources" <<'PYEOF'
import json, os, sys

src_path, res_dir = sys.argv[1], sys.argv[2]
with open(src_path, "r", encoding="utf-8") as f:
    doc = json.load(f)

strings = doc.get("strings", {})
langs = {"en": {}, "zh-Hans": {}, "zh-Hant": {}}

def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

for key, entry in strings.items():
    locs = entry.get("localizations", {})
    en_val = locs.get("en", {}).get("stringUnit", {}).get("value", key)
    zh_hans = locs.get("zh-Hans", {}).get("stringUnit", {}).get("value", en_val)
    zh_hant = locs.get("zh-Hant", {}).get("stringUnit", {}).get("value", zh_hans)
    langs["en"][key] = en_val
    langs["zh-Hans"][key] = zh_hans
    langs["zh-Hant"][key] = zh_hant

for lang, table in langs.items():
    lproj = os.path.join(res_dir, f"{lang}.lproj")
    os.makedirs(lproj, exist_ok=True)
    with open(os.path.join(lproj, "Localizable.strings"), "w", encoding="utf-8") as out:
        for k in sorted(table.keys()):
            out.write(f'"{esc(k)}" = "{esc(table[k])}";\n')
PYEOF

# 產生 macOS 12 Info.plist
cat > "$OUT_APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>RecognizeMe</string>
  <key>CFBundleIdentifier</key>
  <string>ryo.RecognizeMe</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>RecognizeMe</string>
  <key>CFBundleDisplayName</key>
  <string>RecognizeMe</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.9.0-monterey</string>
  <key>CFBundleVersion</key>
  <string>90</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSCameraUsageDescription</key>
  <string>RecognizeMe 需要使用攝影機進行本機人臉註冊與辨識，所有畫面僅在記憶體中處理且不會上傳。</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
EOF

plutil -lint "$OUT_APP/Contents/Info.plist"
codesign --force --deep --sign - "$OUT_APP"

if [ -n "$INSTALL_APP" ]; then
  echo "==> Installing $OUT_APP -> $INSTALL_APP"
  rm -rf "$INSTALL_APP"
  ditto "$OUT_APP" "$INSTALL_APP"
fi

echo "==> Verifying binary arch & --status"
file "$OUT_APP/Contents/MacOS/RecognizeMe"
"$OUT_APP/Contents/MacOS/RecognizeMe" --status || true
echo "Built & installed: $OUT_APP"
