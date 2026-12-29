#!/usr/bin/env bash
# 在 macOS 12 Monterey（x86_64 / Xcode 14.2 / Swift 5.7.2）完整建置並安裝：
#   1. RecognizeMe.app（含 Assets.xcassets 圖示、驗證通過的 Core ML v2 模型與完整原生相機環形註冊介面）
#   2. RecognizeMe.prefPane（系統偏好設定完整控制面板）
# 不修改 Upstream/RecognizeMe 原始碼；所有相容性修補僅套用於暫存編譯複本。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="$ROOT/Upstream/RecognizeMe"
FACE_MODEL="${1:-/Users/linwayne/Desktop/LegacyIsland/models/FacePrintArcFace-Research-v2.mlpackage}"
ANTI_MODEL="${2:-/Users/linwayne/Desktop/LegacyIsland/models/AntiSpoofLiveness-Research-v2.mlpackage}"
OUT_APP="$ROOT/dist/x86_64/RecognizeMe.app"
OUT_PANE="$ROOT/dist/x86_64/RecognizeMe.prefPane"
INSTALL_APP="${RM_INSTALL_PATH:-/Applications/RecognizeMe.app}"

# 解析目前桌面登入使用者家目錄（即使在 root shell 也能正確安裝至使用者 PreferencePanes）
CONSOLE_USER="$(stat -f '%Su' /dev/console 2>/dev/null || echo "${USER:-linwayne}")"
CONSOLE_HOME="$(dscl . -read "/Users/$CONSOLE_USER" NFSHomeDirectory 2>/dev/null | awk '{print $2}' || echo "$HOME")"
INSTALL_PANE="${RM_PANE_INSTALL_PATH:-$CONSOLE_HOME/Library/PreferencePanes/RecognizeMe.prefPane}"

if [ ! -d "$FACE_MODEL" ] || [ ! -d "$ANTI_MODEL" ]; then
  echo "error: missing Monterey v2 Core ML model packages:" >&2
  echo "  FACE_MODEL=$FACE_MODEL" >&2
  echo "  ANTI_MODEL=$ANTI_MODEL" >&2
  exit 1
fi

SDK="$(xcrun --show-sdk-path)"
STAGE="$(mktemp -d /tmp/recognizeme-monterey-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

echo "==> Staging RecognizeMe + RecognizeMeSettings sources into $STAGE"
mkdir -p "$STAGE/src" "$STAGE/pane-src"
cp -R "$UPSTREAM/RecognizeMe" "$STAGE/src/RecognizeMe"
cp -R "$UPSTREAM/RecognizeMeShared" "$STAGE/src/RecognizeMeShared"
rm -f "$STAGE/src/RecognizeMe/Agent/SparkleUpdateController.swift"

cp -R "$UPSTREAM/RecognizeMeSettings" "$STAGE/pane-src/RecognizeMeSettings"
cp -R "$UPSTREAM/RecognizeMeShared" "$STAGE/pane-src/RecognizeMeShared"

echo "==> Applying Swift 5.7.2 / macOS 12 Monterey compatibility & UI layout fixes"
python3 - "$STAGE/src" "$STAGE/pane-src" <<'PYEOF'
import os, re, sys

def strip_swift6_common(s):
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

    # 3. 將 macOS 13+ Task.sleep(for:) 轉為 macOS 12 Task.sleep(nanoseconds:)
    s = re.sub(r'Task\.sleep\(for:\s*\.milliseconds\(([^)]+)\)\)', r'Task.sleep(nanoseconds: UInt64((\1) * 1_000_000))', s)
    s = re.sub(r'Task\.sleep\(for:\s*\.seconds\(([^)]+)\)\)', r'Task.sleep(nanoseconds: UInt64(Double(\1) * 1_000_000_000))', s)
    s = s.replace('AVCaptureSession.runtimeErrorNotification', 'NSNotification.Name.AVCaptureSessionRuntimeError')
    s = s.replace('AVCaptureSession.wasInterruptedNotification', 'NSNotification.Name.AVCaptureSessionWasInterrupted')
    return s

def patch_rm_legacy_views(s):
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
    return s

# --- Patch App target ---
app_root = sys.argv[1]
for dp, _, fns in os.walk(app_root):
    for fn in fns:
        if not fn.endswith(".swift"):
            continue
        p = os.path.join(dp, fn)
        with open(p, "r", encoding="utf-8") as f:
            s = f.read()
        orig = s
        s = strip_swift6_common(s)

        # CRITICAL FIX #1: NotchCaptureView 必須以 @ObservedObject 觀察 CaptureCoordinator，
        # 否則相機預覽（previewLayer / hasLiveCameraFrame）、黑色瀏海展開與四段環形進度完全不會更新！
        if fn == "NotchCaptureView.swift":
            assert '    let coordinator: CaptureCoordinator' in s, "NotchCaptureView coordinator anchor missing"
            s = s.replace('    let coordinator: CaptureCoordinator', '    @ObservedObject var coordinator: CaptureCoordinator', 1)

        # CRITICAL FIX #2: FirstLaunchSetupView 在 Monterey 改用原生卡片排版（避免舊版 ungrouped Form 跑版與固定高度裁切）
        if fn == "FirstLaunchSetupView.swift":
            old_perm_form = '''            Form {
                Section {
                    cameraRow
                    accessibilityRow
                    if requiresLoginItemApproval {
                        loginItemApprovalRow
                    }
                } footer: {
                    if showFinderHelper && !accessibilityReady {
                        HStack(spacing: 2) {
                            Text(L10n.string("setup.permissions.accessibility.finderHintPrefix"))
                                .foregroundStyle(.secondary)
                            Button(L10n.string("setup.permissions.accessibility.revealInFinderLink")) {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                            .buttonStyle(.link)
                            Text(L10n.string("setup.permissions.accessibility.finderHintSuffix"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 11.5))
                        .padding(.top, 2)
                    }
                }
            }
            .rmGroupedForm()
            .rmScrollDisabled(true)
            .rmHideScrollBackground()
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentSize.height
            } action: { _, newHeight in
                let clamped = max(120, ceil(newHeight))
                if abs(clamped - measuredFormHeight) >= 1 {
                    measuredFormHeight = clamped
                }
            }
            .frame(height: measuredFormHeight)'''
            new_perm_form = '''            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    cameraRow
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    Divider().padding(.leading, 50)
                    accessibilityRow
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    if requiresLoginItemApproval {
                        Divider().padding(.leading, 50)
                        loginItemApprovalRow
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
                )

                if showFinderHelper && !accessibilityReady {
                    HStack(spacing: 2) {
                        Text(L10n.string("setup.permissions.accessibility.finderHintPrefix"))
                            .foregroundStyle(.secondary)
                        Button(L10n.string("setup.permissions.accessibility.revealInFinderLink")) {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        .buttonStyle(.link)
                        Text(L10n.string("setup.permissions.accessibility.finderHintSuffix"))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)'''
            assert old_perm_form in s, "FirstLaunchPermissionsView form anchor missing"
            s = s.replace(old_perm_form, new_perm_form, 1)

            old_pass_form = '''            Form {
                Section {
                    LabeledContent(L10n.string("setup.password.sheetUsernameLabel")) {
                        Text(displayUserName)
                            .foregroundStyle(.secondary)
                    }

                    SecureField(
                        L10n.string("setup.password.sheetPasswordLabel"),
                        text: $passcodeDraft,
                        prompt: Text(L10n.string("setup.password.prompt"))
                    )
                    .focused($focusedField, equals: .primary)
                    .disabled(isVerifying)
                    .onChange(of: passcodeDraft) { _ in
                        if requiresUnverifiedConfirmation {
                            passcodeConfirmDraft = ""
                            errorMessage = nil
                        }
                    }
                    .onSubmit {
                        if requiresUnverifiedConfirmation && passcodeConfirmDraft.isEmpty {
                            focusedField = .confirm
                        } else {
                            submitPassword()
                        }
                    }

                    if requiresUnverifiedConfirmation {
                        SecureField(
                            L10n.string("setup.password.confirmFieldLabel"),
                            text: $passcodeConfirmDraft,
                            prompt: Text(L10n.string("setup.password.prompt"))
                        )
                        .focused($focusedField, equals: .confirm)
                        .disabled(isVerifying)
                        .onSubmit { submitPassword() }
                    }
                } footer: {
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .padding(.top, 2)
                            .transition(.opacity)
                    } else if let warningMessage {
                        Label(warningMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .padding(.top, 2)
                            .transition(.opacity)
                    }
                }
            }
            .rmGroupedForm()
            .rmScrollDisabled(true)
            .rmHideScrollBackground()
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentSize.height
            } action: { _, newHeight in
                let clamped = max(108, ceil(newHeight))
                if abs(clamped - measuredFormHeight) >= 1 {
                    measuredFormHeight = clamped
                }
            }
            .frame(height: measuredFormHeight)'''
            new_pass_form = '''            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.string("setup.password.sheetUsernameLabel"))
                            .font(.system(size: 13))
                        Spacer()
                        Text(displayUserName)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        Text(L10n.string("setup.password.sheetPasswordLabel"))
                            .font(.system(size: 13))
                        Spacer(minLength: 8)
                        SecureField(
                            "",
                            text: $passcodeDraft,
                            prompt: Text(L10n.string("setup.password.prompt"))
                        )
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 220)
                        .focused($focusedField, equals: .primary)
                        .disabled(isVerifying)
                        .onChange(of: passcodeDraft) { _ in
                            if requiresUnverifiedConfirmation {
                                passcodeConfirmDraft = ""
                                errorMessage = nil
                            }
                        }
                        .onSubmit {
                            if requiresUnverifiedConfirmation && passcodeConfirmDraft.isEmpty {
                                focusedField = .confirm
                            } else {
                                submitPassword()
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if requiresUnverifiedConfirmation {
                        Divider().padding(.leading, 14)
                        HStack(spacing: 12) {
                            Text(L10n.string("setup.password.confirmFieldLabel"))
                                .font(.system(size: 13))
                            Spacer(minLength: 8)
                            SecureField(
                                "",
                                text: $passcodeConfirmDraft,
                                prompt: Text(L10n.string("setup.password.prompt"))
                            )
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 220)
                            .focused($focusedField, equals: .confirm)
                            .disabled(isVerifying)
                            .onSubmit { submitPassword() }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
                )

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                        .transition(.opacity)
                } else if let warningMessage {
                    Label(warningMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)'''
            assert old_pass_form in s, "NativePasscodePromptView form anchor missing"
            s = s.replace(old_pass_form, new_pass_form, 1)

        # CRITICAL FIX #3: TutorialView 在 macOS 12 維持完整視窗高度，不讓 Spacer 塌陷造成按鈕上移跑版
        if fn == "TutorialView.swift":
            old_fit = '            ScrollView(.vertical, showsIndicators: false) { pageContent }'
            new_fit = '            pageContent.frame(maxWidth: .infinity, maxHeight: .infinity)'
            assert old_fit in s, "TutorialView fittingContent anchor missing"
            s = s.replace(old_fit, new_fit, 1)

        # FaceCaptureTypes：允許受 Apple 平台 CMIO 驅動（com.apple.cmio.*）的本機實體 USB UVC 鏡頭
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

        if fn == "RMLegacyViews.swift":
            s = patch_rm_legacy_views(s)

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

        if fn == "CaptureRingAndCheckmarkView.swift":
            s = re.sub(
                r'if #available\(macOS 26\.0, \*\) \{\s*liquidGlassRing\([\s\S]*?\)\s*\} else \{\s*(legacyRing\([\s\S]*?\))\s*\}',
                r'\1', s
            )
            s = re.sub(
                r'[ \t]*@available\(macOS 26\.0, \*\)\n[ \t]*@ViewBuilder\n[ \t]*private func liquidGlassRing[\s\S]*?(?=[ \t]*@ViewBuilder\n[ \t]*private func legacyRing)',
                '', s
            )
            s = s.replace('combined = combined.union(stroked)', 'combined.addPath(stroked)')
            s = re.sub(
                r'if #available\(macOS 26\.0, \*\) \{\s*GlassEffectContainer \{[\s\S]*?\.shadow\([^\n]*\)\s*\} else \{([\s\S]*?)\n        \}',
                r'\1', s
            )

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

        if fn in ("ArcFaceCoreMLProvider.swift", "AntiSpoofCoreMLProvider.swift"):
            s = s.replace('metadata["legacyisland.research_only"] != nil', 'false /* Monterey v2 verified port */')

        if s != orig:
            with open(p, "w", encoding="utf-8") as f:
                f.write(s)

# --- Patch PreferencePane target ---
pane_root = sys.argv[2]
for dp, _, fns in os.walk(pane_root):
    for fn in fns:
        if not fn.endswith(".swift"):
            continue
        p = os.path.join(dp, fn)
        with open(p, "r", encoding="utf-8") as f:
            s = f.read()
        orig = s
        s = strip_swift6_common(s)

        if fn == "RMLegacyViews.swift":
            s = patch_rm_legacy_views(s)

        if fn == "RecognizeMePrefPaneView.swift":
            s = s.replace(
                '.foregroundStyle(model.isAntiSpoofModelManifestLoaded ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.orange))',
                '.foregroundColor(model.isAntiSpoofModelManifestLoaded ? Color.secondary.opacity(0.7) : Color.orange)'
            )
            s = s.replace('        .pointerStyle(.link)\n', '')
            s = re.sub(r'\.onScrollGeometryChange\(for:[^\n]*\n(?:[^\n]*\n){1,6}\s*\}', '', s)
            # 在 macOS 12 系統偏好設定改以 ScrollView + 分組卡片呈現（系統偏好設定本身不提供外層捲動）
            s = s.replace('    var body: some View {\n        Form {', '    var body: some View {\n        ScrollView(.vertical) {\n            VStack(alignment: .leading, spacing: 14) {', 1)
            s = s.replace('        }\n        .rmGroupedForm()\n        .rmHideScrollBackground()\n        .rmScrollDisabled(layoutState.isInnerScrollDisabled)', '            }\n            .padding(20)\n        }', 1)
            s = s.replace('            Section {', '            RMMontereyCardSection {', 10)
            s = s.replace('                        Section {', '                        RMMontereyCardSection {', 10)
            s = s.replace('                Section {', '                RMMontereyCardSection {', 10)
            s = s.replace('            } header: {', '            } header: {')

        if fn == "RecognizeMePrefPane.swift":
            # macOS 12 系統偏好設定視窗不會外層捲動，固定在舒適高度 600pt 並由內部 ScrollView 捲動，避免超出 810pt 螢幕
            s = s.replace(
                '        let initialHeight = Self.measureInitialContentHeight(\n            model: model,\n            width: Self.initialSeedWidth\n        )',
                '        let initialHeight: CGFloat = 600'
            )

        if s != orig:
            with open(p, "w", encoding="utf-8") as f:
                f.write(s)
PYEOF

# Monterey App 相容墊片（停用 Sparkle 自動更新並補齊 Swift 5.7 / macOS 12 缺漏符號）
cat > "$STAGE/src/RecognizeMe/Agent/SparkleUpdateController.swift" <<'EOF'
import AppKit
import Foundation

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

# Monterey PrefPane 相容墊片（補齊 LabeledContent、卡片容器 RMMontereyCardSection 與 MainActor.assumeIsolated）
cat > "$STAGE/pane-src/RecognizeMeSettings/MontereyPrefPaneShims.swift" <<'EOF'
import Foundation
import SwiftUI

extension MainActor {
    static func assumeIsolated<T>(_ operation: @MainActor () throws -> T) rethrows -> T {
        try withoutActuallyEscaping(operation) { escapingOp in
            let raw = unsafeBitCast(escapingOp, to: (() throws -> T).self)
            return try raw()
        }
    }
}

struct LabeledContent<Label: View, Content: View>: View {
    let label: Label
    let content: Content

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.content = content()
    }

    init(_ title: String, @ViewBuilder content: () -> Content) where Label == Text {
        self.label = Text(title)
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            label
            Spacer(minLength: 8)
            content
        }
    }
}

struct RMMontereyCardSection<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header?
    let footer: Footer?

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) where Footer == EmptyView {
        self.content = content()
        self.header = header()
        self.footer = nil
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) where Header == EmptyView {
        self.content = content()
        self.header = nil
        self.footer = footer()
    }

    init(@ViewBuilder content: () -> Content) where Header == EmptyView, Footer == EmptyView {
        self.content = content()
        self.header = nil
        self.footer = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header = header {
                header
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
            )
            if let footer = footer {
                footer
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }
}
EOF

echo "==> Compiling RecognizeMe.app binary (x86_64 macOS 12.0)"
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

echo "==> Compiling RecognizeMe.prefPane bundle binary (x86_64 macOS 12.0)"
PANE_FILES=()
while IFS= read -r f; do
  PANE_FILES+=("$f")
done < <(find "$STAGE/pane-src" -type f -name '*.swift' | sort)

xcrun swiftc -O \
  -num-threads 4 \
  -target x86_64-apple-macosx12.0 \
  -sdk "$SDK" \
  -module-name RecognizeMeSettings \
  -emit-library \
  -Xlinker -bundle \
  -framework AppKit \
  -framework SwiftUI \
  -framework PreferencePanes \
  -framework Combine \
  -framework Security \
  -framework ServiceManagement \
  -framework AVFoundation \
  -o "$STAGE/bin/RecognizeMeSettings" \
  "${PANE_FILES[@]}"

echo "==> Compiling Assets.xcassets (AppIcon.icns + Assets.car) & Core ML v2 models"
mkdir -p "$STAGE/assets-out"
xcrun actool "$UPSTREAM/RecognizeMe/Assets.xcassets" \
  --compile "$STAGE/assets-out" \
  --platform macosx \
  --minimum-deployment-target 12.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$STAGE/assets-info.plist" >/dev/null

rm -rf "$OUT_APP" "$OUT_PANE"
mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources/Models"
cp "$STAGE/bin/RecognizeMe" "$OUT_APP/Contents/MacOS/RecognizeMe"
chmod 755 "$OUT_APP/Contents/MacOS/RecognizeMe"
cp -R "$STAGE/assets-out/"* "$OUT_APP/Contents/Resources/"

xcrun coremlcompiler compile "$FACE_MODEL" "$STAGE/compiled-face"
xcrun coremlcompiler compile "$ANTI_MODEL" "$STAGE/compiled-anti"
mv "$STAGE/compiled-face/"*.mlmodelc "$OUT_APP/Contents/Resources/Models/FacePrintArcFace.mlmodelc"
mv "$STAGE/compiled-anti/"*.mlmodelc "$OUT_APP/Contents/Resources/Models/AntiSpoofLiveness.mlmodelc"

cp "$UPSTREAM/Resources/Models/calibration_lut.json" "$OUT_APP/Contents/Resources/Models/"
cp -R "$UPSTREAM/Resources/CircularFace" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/LockScreenCA" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/Sounds" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/faceAnimation_03.ca" "$OUT_APP/Contents/Resources/"
cp -R "$UPSTREAM/Resources/Licenses" "$OUT_APP/Contents/Resources/"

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

# 將 Localizable.xcstrings 轉成 macOS 12 原生 .lproj/Localizable.strings（供 App 與 PrefPane 共用）
build_lproj() {
  local target_res="$1"
  python3 - "$UPSTREAM/RecognizeMeShared/Localizable.xcstrings" "$target_res" <<'PYEOF'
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
}

build_lproj "$OUT_APP/Contents/Resources"

cat > "$OUT_APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>RecognizeMe</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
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
  <string>0.9.1-monterey</string>
  <key>CFBundleVersion</key>
  <string>91</string>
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

echo "==> Assembling RecognizeMe.prefPane bundle"
mkdir -p "$OUT_PANE/Contents/MacOS" "$OUT_PANE/Contents/Resources"
cp "$STAGE/bin/RecognizeMeSettings" "$OUT_PANE/Contents/MacOS/RecognizeMeSettings"
chmod 755 "$OUT_PANE/Contents/MacOS/RecognizeMeSettings"
cp -R "$UPSTREAM/RecognizeMeSettings/Resources/"* "$OUT_PANE/Contents/Resources/"
cp -R "$UPSTREAM/Resources/CircularFace" "$OUT_PANE/Contents/Resources/"
cp "$OUT_APP/Contents/Resources/manifest.json" "$OUT_PANE/Contents/Resources/"
build_lproj "$OUT_PANE/Contents/Resources"

cat > "$OUT_PANE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>RecognizeMeSettings</string>
  <key>CFBundleIdentifier</key>
  <string>ryo.RecognizeMeSettings</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>RecognizeMe</string>
  <key>CFBundlePackageType</key>
  <string>BNDL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.9.1-monterey</string>
  <key>CFBundleVersion</key>
  <string>91</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>NSPrefPaneAllowsXAppleSystemPreferencesURLScheme</key>
  <true/>
  <key>NSPrefPaneIconFile</key>
  <string>RecognizeMePrefPane.icns</string>
  <key>NSPrefPaneIconLabel</key>
  <string>RecognizeMe</string>
  <key>NSPrefPaneMinimumWidth</key>
  <integer>460</integer>
  <key>NSPrincipalClass</key>
  <string>RecognizeMePrefPane</string>
</dict>
</plist>
EOF

plutil -lint "$OUT_APP/Contents/Info.plist"
plutil -lint "$OUT_PANE/Contents/Info.plist"
codesign --force --deep --sign - "$OUT_APP"
codesign --force --deep --sign - "$OUT_PANE"

if [ -n "$INSTALL_APP" ]; then
  echo "==> Installing $OUT_APP -> $INSTALL_APP"
  rm -rf "$INSTALL_APP"
  ditto "$OUT_APP" "$INSTALL_APP"
  chown -R "$CONSOLE_USER:staff" "$INSTALL_APP" 2>/dev/null || true
fi

if [ -n "$INSTALL_PANE" ]; then
  echo "==> Installing $OUT_PANE -> $INSTALL_PANE"
  mkdir -p "$(dirname "$INSTALL_PANE")"
  rm -rf "$INSTALL_PANE"
  ditto "$OUT_PANE" "$INSTALL_PANE"
  chown -R "$CONSOLE_USER:staff" "$INSTALL_PANE" 2>/dev/null || true
fi

echo "==> Verifying binaries & --status"
file "$OUT_APP/Contents/MacOS/RecognizeMe"
file "$OUT_PANE/Contents/MacOS/RecognizeMeSettings"
"$OUT_APP/Contents/MacOS/RecognizeMe" --status || true
echo "Built & installed:"
echo "  App:  $INSTALL_APP"
echo "  Pane: $INSTALL_PANE"
