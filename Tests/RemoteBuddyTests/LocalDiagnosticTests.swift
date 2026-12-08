import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Local structured diagnostics")
struct LocalDiagnosticTests {
    @Test func structuredEventsAreWrittenToTheLocalLog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("runtime.log")
        let logger = AppLogger(logURL: log, reportFailure: { _ in })
        let entry = "SETTINGS loaded category=remote_profiles count=1"
        logger.write(entry)
        logger.flush()
        let text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.contains(entry))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(files == [".remotebuddy-diagnostic-log.lock", "runtime.log"])
    }

    @Test func diagnosticErrorsKeepStructuredContextWithoutCapturingDescriptions() {
        let error = NSError(domain: "Runtime", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "user supplied text",
            NSFilePathErrorKey: "/Users/probe/Remote Buddy/Driver.swift",
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 13),
        ])
        let detail = AppLogger.errorFields(error)
        #expect(detail.contains("error_domain=Runtime error_code=3"))
        #expect(detail.contains("underlying_domain=NSPOSIXErrorDomain underlying_code=13"))
        #expect(detail.contains("/Users/probe/Remote Buddy/Driver.swift"))
        #expect(!detail.contains("user supplied text"))
    }

    @Test func disabledLoggingDoesNotCreateAnEventFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("runtime.log")
        let logger = AppLogger(logURL: log, reportFailure: { _ in }, isEnabled: false)
        logger.write("SETTINGS loaded category=remote_profiles count=1")
        logger.flush()
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(logger.appendingRecentLog(to: "Summary") == "Summary")
    }

    @Test func copiedDiagnosticsIncludeTheLatestThreeHundredRuntimeLinesAcrossRotation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let logger = AppLogger(
            logURL: directory.appendingPathComponent("runtime.log"),
            maximumFileSize: 8 * 1_024,
            reportFailure: { _ in }
        )
        #expect(logger.appendingRecentLog(to: "Summary") == "Summary")

        logger.write("record=0")
        #expect(logger.appendingRecentLog(to: "Summary").contains("record=0\n"))

        for number in 1...305 {
            logger.write("record=\(number)")
        }

        let copied = logger.appendingRecentLog(to: "Summary")
        let expectedRecords = (6...305).map { "record=\($0)" }
        let copiedRecords = copied.split(separator: "\n").compactMap { line in
            line.split(separator: " ").last.map(String.init)
        }.filter { $0.hasPrefix("record=") }
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.contains { $0.hasPrefix("runtime.part-") })
        #expect(copied.hasPrefix("Summary\n\n"))
        #expect(copiedRecords == expectedRecords)
    }
    @Test func copiedDiagnosticsIncludePreviousSessionAndSkipSymlinks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let previous = directory.appendingPathComponent("remotebuddy.app-previous.log")
        let now = Date()
        let first = AppLogger(logURL: previous)
        first.writeSynchronously("device=example report=022102", at: now)
        let unrelated = directory.appendingPathComponent("unrelated.txt")
        try Data("Remote Buddy runtime log (UTF-8)\nnot a diagnostic record\n".utf8).write(to: unrelated)
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("remotebuddy.app-symlink.log"), withDestinationURL: unrelated
        )
        let second = AppLogger(logURL: directory.appendingPathComponent("remotebuddy.app-current.log"))
        second.writeSynchronously("second process started", at: now.addingTimeInterval(1))
        let copied = second.appendingRecentLog(to: "Summary")
        #expect(copied.contains("device=example report=022102"))
        #expect(copied.contains("second process started"))
        #expect(!copied.contains("not a diagnostic record"))
    }

    @Test func writesStayOnOwnedSessionDescriptorWhenThePathIsReplaced() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("runtime.log")
        let owned = directory.appendingPathComponent("owned.log")
        let unrelated = directory.appendingPathComponent("user-data")
        let logger = AppLogger(logURL: log, reportFailure: { _ in })
        try FileManager.default.moveItem(at: log, to: owned)
        try Data("untouched".utf8).write(to: unrelated)
        try FileManager.default.createSymbolicLink(at: log, withDestinationURL: unrelated)
        logger.writeSynchronously("owned session", at: Date())
        #expect(try String(contentsOf: unrelated, encoding: .utf8) == "untouched")
        #expect(try String(contentsOf: owned, encoding: .utf8).contains("owned session"))
    }

    @Test func settingsDiagnosticSnapshotContainsComprehensiveRedactedInfo() {
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: "1.2.3",
            appBuild: "42",
            macosVersion: "15.3.1",
            architecture: "arm64",
            isRosetta: false,
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false,
            remoteConnected: true,
            remoteModel: "小米蓝牙遥控器 (xiaomi)",
            virtualMicrophoneReady: true,
            audioOutputReady: true,
            voiceTool: "wechat",
            voiceShortcutName: "Ctrl (⌃) + Shift (⇧) + R",
            runtimeLogAvailable: true,
            runtimeLogPath: "/tmp/test.log",
            runtimeLogSizeBytes: 2048,
            generatedAt: Date(timeIntervalSince1970: 1700000000)
        )

        let summary = snapshot.summary
        #expect(summary.contains("1.2.3 (Build 42)"))
        #expect(summary.contains("15.3.1 (arm64)"))
        #expect(summary.contains("蓝牙 / Bluetooth: 已授权 (Granted)"))
        #expect(summary.contains("辅助功能 / Accessibility: 未授权 (Denied)"))
        #expect(summary.contains("遥控器连接 / Remote Connected: 已连接 (Yes) [小米蓝牙遥控器 (xiaomi)]"))
        #expect(summary.contains("虚拟麦克风驱动 / Virtual Mic Driver: 已就绪 (Ready)"))
        #expect(summary.contains("语音工具 / Voice Tool: wechat"))
        #expect(summary.contains("语音快捷键 / Voice Shortcut: Ctrl (⌃) + Shift (⇧) + R"))
        #expect(summary.contains("日志文件状态 / Log Available: 存在"))
        #expect(!summary.contains("Privacy Notice"))
        #expect(!summary.contains("```yaml"))

        var writtenSummary: String?
        var writtenAudit: String?
        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { writtenSummary = $0 },
            writeAuditLog: { writtenAudit = $0 }
        )
        #expect(writtenSummary == summary)
        #expect(writtenAudit?.contains("SETTINGS DIAGNOSTICS copied") == true)
        #expect(writtenAudit?.contains("bluetooth=true") == true)
        #expect(writtenAudit?.contains("accessibility=false") == true)
    }

    @Test func diagnosticSnapshotPreservesLogPathAndDeviceNames() {
        let logPath = "/Users/test-user/Library/Logs/RemoteBuddy/remotebuddy.log"
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: "1.0.0", bluetoothGranted: true, inputMonitoringGranted: true,
            accessibilityGranted: true, runtimeLogAvailable: true, runtimeLogPath: logPath
        )
        #expect(snapshot.runtimeLogPath == logPath)
        #expect(snapshot.summary.contains(logPath))
        #expect(AppLogger.deviceName("  Living Room Siri Remote  ") == "Living Room Siri Remote")
        #expect(AppLogger.deviceName(nil) == "unknown")
        #expect(BluetoothBridgeState.ready("Living Room Siri Remote").logDescription == "ready(Living Room Siri Remote)")
    }

    @Test func loggerCanBeToggledOffAndBackOnAtRuntime() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let logURL = directory.appendingPathComponent("runtime.log")
        let logger = AppLogger(logURL: logURL, reportFailure: { _ in }, isEnabled: true)

        logger.write("first entry")
        logger.flush()
        #expect(try String(contentsOf: logURL, encoding: .utf8).contains("first entry"))

        logger.setEnabled(false)
        #expect(!logger.isEnabled)
        logger.write("suppressed entry")
        logger.flush()

        let textWhileDisabled = try String(contentsOf: logURL, encoding: .utf8)
        #expect(textWhileDisabled.contains("LOGS disabled_by_user"))
        #expect(!textWhileDisabled.contains("suppressed entry"))

        logger.setEnabled(true)
        #expect(logger.isEnabled)
        logger.write("resumed entry")
        logger.flush()

        let textAfterReenable = try String(contentsOf: logURL, encoding: .utf8)
        #expect(textAfterReenable.contains("LOGS enabled_by_user"))
        #expect(textAfterReenable.contains("resumed entry"))
        #expect(!textAfterReenable.contains("suppressed entry"))
    }

    @Test func loggerStartingDisabledCreatesFileOnlyAfterBeingEnabled() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let logURL = directory.appendingPathComponent("deferred.log")
        let logger = AppLogger(logURL: logURL, reportFailure: { _ in }, isEnabled: false)

        logger.write("ignored before enable")
        logger.flush()
        #expect(!FileManager.default.fileExists(atPath: logURL.path))

        logger.setEnabled(true)
        logger.write("written after enable")
        logger.flush()

        let contents = try String(contentsOf: logURL, encoding: .utf8)
        #expect(contents.contains("LOGS enabled_by_user"))
        #expect(contents.contains("written after enable"))
        #expect(!contents.contains("ignored before enable"))
    }

    @Test @MainActor func diagnosticLoggingPreferenceDefaultsTrueAndPersists() throws {
        let defaults = EphemeralUserDefaults()

        #expect(AppLogger.shouldEnableSharedLogging(arguments: ["RemoteBuddy"], environment: [:], defaults: defaults))
        #expect(!AppLogger.shouldEnableSharedLogging(arguments: ["TestBundle.xctest"], environment: [:], defaults: defaults))

        let settings = AppSettings(defaults: defaults)
        #expect(settings.diagnosticLoggingEnabled)

        settings.diagnosticLoggingEnabled = false
        #expect(!AppLogger.shouldEnableSharedLogging(arguments: ["RemoteBuddy"], environment: [:], defaults: defaults))
        #expect(!AppSettings(defaults: defaults).diagnosticLoggingEnabled)

        settings.diagnosticLoggingEnabled = true
        #expect(AppLogger.shouldEnableSharedLogging(arguments: ["RemoteBuddy"], environment: [:], defaults: defaults))
        #expect(AppSettings(defaults: defaults).diagnosticLoggingEnabled)

        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: "1.0.0",
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            runtimeLogEnabled: false,
            runtimeLogAvailable: false
        )
        #expect(snapshot.summary.contains("日志记录状态 / Logging Enabled: 已关闭 (Disabled)"))
        #expect(snapshot.summary.contains("日志文件状态 / Log Available: 未找到 (Not Found)"))

        let localization = LocalizationStore(settings: settings)
        for key in [
            "diagnostics.logs.enabled.title",
            "diagnostics.logs.enabled.detail",
            "diagnostics.logs.disabled_empty",
            "diagnostics.logs.disabled_empty.detail",
        ] {
            localization.select(.english)
            let english = localization.text(key)
            localization.select(.simplifiedChinese)
            let chinese = localization.text(key)
            #expect(english != key)
            #expect(chinese != key)
            #expect(english != chinese)
        }
    }

    @Test @MainActor func settingsDiagnosticCaptureIncludesTapModeAndFullConfiguration() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        settings.onboardingStep = .complete
        settings.setOnboardingVoiceTool(.typeless)
        settings.voiceKeyMode = .suggestedShortcut
        settings.voiceShortcutState = .secondary(.rightCommand)
        settings.voiceFnTapModeEnabled = true
        settings.bypassInputSourceSwitching = true
        settings.voiceAutoStopDuration = .fifteenMinutes
        settings.g9n9nBluetoothLogRecoveryEnabled = true
        settings.setAllApplicationIntegrations(enabled: false)
        settings.setApplicationIntegration(.weChat, enabled: true)
        settings.setApplicationIntegration(.chatGPT, enabled: true)
        settings.verifiedVoiceToolBinding = VoiceToolUserBinding(
            tool: .typeless,
            shortcut: .suggestedShortcut,
            gestureMode: .toggle,
            source: .documentedDefault,
            validationState: .verified
        )
        let profile = RemoteDeviceProfile(
            model: .chromecastVoiceRemote,
            customName: "Living Room",
            bluetoothIdentifier: UUID(uuidString: "DEEA022C-813B-5851-318E-37394085A944"),
            gainDB: 14.5,
            hidInputMode: .bluetoothLogRecovery,
            voiceButtonMode: .holdToTalk,
            mappings: AppSettings.defaultMappings(for: .chromecastVoiceRemote)
        )
        settings.remoteDeviceProfiles = [profile]
        settings.selectedRemoteProfileID = profile.id

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.voiceFnTapSession.setEnabled(true)
        model.isVoiceTriggerEnabled = true
        model.bluetoothLoggingProfileStatus = .installed
        model.voiceKeyCompatibilityWarning = .karabiner
        let localization = LocalizationStore(settings: settings)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let logger = AppLogger(logURL: directory.appendingPathComponent("diag.log"), reportFailure: { _ in })

        let snapshot = SettingsDiagnosticSnapshot.capture(
            appVersion: "26.12.04",
            appBuild: "1109",
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            settings: settings,
            model: model,
            localization: localization,
            logger: logger,
            systemFunctionKeyUsage: .assigned
        )

        let summary = snapshot.summary
        #expect(summary.contains("**界面语言 / App Language:** zh-Hans (zh-Hans)"))
        #expect(summary.contains("**引导向导 / Onboarding:** 已完成 (Completed, v\(AppSettings.currentOnboardingVersion))"))
        #expect(summary.contains("系统 Fn 键占用 / System Fn Key Usage: assigned"))
        #expect(summary.contains("语音快捷键兼容提示 / Voice Shortcut Warning: karabiner"))
        #expect(summary.contains("已配置遥控器 / Saved Remotes: 1 (selected=\(profile.id.uuidString))"))
        #expect(summary.contains("hidInput=bluetooth_log_recovery"))
        #expect(summary.contains("voiceButton=hold_to_talk"))
        #expect(summary.contains("gain=14.5dB"))
        #expect(summary.contains("G9N9N 蓝牙日志恢复 / G9N9N BTLE Log Recovery: 已开启 (Enabled) (profile=installed)"))
        #expect(summary.contains("音频输出 / Audio Output:"))
        #expect(summary.contains("按键映射状态 / Button Mapping Status: button_mapping.status.disabled (matched_services=0, applied=false, voice_neutralized=false, power_suppressed=false, verification_failed=false)"))
        #expect(summary.contains("语音工具 / Voice Tool: typeless"))
        #expect(summary.contains("configured=shortcut:15:393216, temporary=right_command, trigger_active=true, status=voice_button.status.preparing"))
        #expect(summary.contains("点按热键模式 / Tap Hotkey Mode: 已开启 (Enabled) (effective=true, session_enabled=true, cleanup_blocked=false, cleanup_pending=false)"))
        #expect(summary.contains("已验证工具绑定 / Verified Voice Binding: tool=typeless shortcut=shortcut:15:393216 gesture=toggle source=documented_default state=verified"))
        #expect(summary.contains("全局快捷键直通 / Bypass Input Source Switch: 已开启 (Enabled)"))
        #expect(summary.contains("自动停麦上限 / Voice Auto-Stop: 15 min"))
        #expect(summary.contains("已启用应用集成 / App Integrations: chatGPT, weChat"))
        #expect(summary.contains("配置健康状态 / Settings Health: corrupted=none, persistence_failed=none"))
        #expect(snapshot.auditLog.contains("voice_tool=typeless voice_key=shortcut:15:393216 tap_mode=true"))
    }

}
