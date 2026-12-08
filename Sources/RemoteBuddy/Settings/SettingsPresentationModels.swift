import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Codable, Identifiable {
    case connection
    case integration
    case mapping
    case commonPhrases
    case permissions
    case general
    case applicationIntegration
    case about

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .connection: return "settings.section.connection"
        case .integration: return "settings.section.integration"
        case .mapping: return "settings.section.buttons"
        case .commonPhrases: return "common_phrases.title"
        case .permissions: return "settings.section.permissions"
        case .general: return "settings.section.general"
        case .applicationIntegration: return "application_integration.title"
        case .about: return "settings.section.about"
        }
    }

    var systemImage: String {
        switch self {
        case .connection: return "appletvremote.gen4"
        case .integration: return "waveform"
        case .mapping: return "keyboard"
        case .commonPhrases: return "text.quote"
        case .permissions: return "lock.shield"
        case .general: return "slider.horizontal.3"
        case .applicationIntegration: return "cursorarrow.click"
        case .about: return "info.circle"
        }
    }
}

enum SettingsPermissionKind {
    case bluetooth
    case inputMonitoring
    case accessibility
}

struct SystemPermissionOverrides: Equatable, Sendable {
    var bluetooth: CBManagerAuthorization?
    var inputMonitoring: Bool?
    var accessibility: Bool?
    var postEventAccess: Bool? = nil

    static let allGranted = SystemPermissionOverrides(
        bluetooth: .allowedAlways,
        inputMonitoring: true,
        accessibility: true,
        postEventAccess: true
    )
}

enum SettingsPermissionAction: Equatable {
    case request
    case openSystemSettings(String)

    var titleKey: String {
        switch self {
        case .request:
            "permission.action.request"
        case .openSystemSettings:
            "permission.action.open_settings"
        }
    }
}

struct SettingsDiagnosticSnapshot: Equatable {
    let appVersion: String
    let appBuild: String
    let macosVersion: String
    let architecture: String
    let isRosetta: Bool
    let appLanguage: String
    let onboardingCompleted: Bool
    let onboardingCompletedVersion: Int
    let onboardingStep: String
    let bluetoothGranted: Bool
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool
    let postEventAccessGranted: Bool
    let systemFunctionKeyUsage: String
    let voiceKeyCompatibilityWarning: String
    let remoteConnected: Bool
    let remoteModel: String
    let savedRemoteCount: Int
    let selectedRemoteProfileID: String
    let g9n9nBluetoothLogRecoveryEnabled: Bool
    let bluetoothLoggingProfileStatus: String
    let virtualMicrophoneReady: Bool
    let audioOutputReady: Bool
    let audioStatusKey: String
    let audioOutputVerified: Bool
    let voiceTool: String
    let voiceShortcutName: String
    let configuredVoiceKeyMode: String
    let temporaryVoiceKeyMode: String?
    let voiceTriggerEnabled: Bool
    let voiceShortcutStatusKey: String
    let voiceFnTapModeEnabled: Bool
    let effectiveVoiceFnTapModeEnabled: Bool
    let voiceTapSessionEnabled: Bool
    let voiceTapSessionCleanupBlocked: Bool
    let voiceTapSessionRequiresCleanup: Bool
    let verifiedVoiceBindingSummary: String
    let bypassInputSourceSwitching: Bool
    let voiceAutoStopMinutes: Int
    let enabledApplicationIntegrations: [String]
    let corruptedSettingKeys: [String]
    let persistenceFailedSettingKeys: [String]
    let runtimeLogEnabled: Bool
    let runtimeLogAvailable: Bool
    let runtimeLogPath: String
    let runtimeLogSizeBytes: Int64?
    let runtimePermissionIssue: String
    let runtimePermissionIssueUpdatedAt: Date?
    let runtimePermissionDiagnosisTrigger: String
    let connectionStatusKey: String
    let hidStatusKey: String
    let hidMappingMatchedServices: Int
    let hidMappingApplied: Bool
    let hidVoiceKeyNeutralized: Bool
    let hidPowerKeySuppressed: Bool
    let hidLastApplyFailedVerification: Bool
    let generatedAt: Date

    /// Tests construct minimal snapshots via defaulted parameters; production code must use `capture(...)`.
    init(
        appVersion: String,
        appBuild: String = "1",
        macosVersion: String = FirstUseDiagnosticSnapshot.systemVersion,
        architecture: String = FirstUseDiagnosticSnapshot.architecture,
        isRosetta: Bool = FirstUseDiagnosticSnapshot.runningUnderRosetta == "true",
        appLanguage: String = "system",
        onboardingCompleted: Bool = true,
        onboardingCompletedVersion: Int = 1,
        onboardingStep: String = "complete",
        bluetoothGranted: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool,
        postEventAccessGranted: Bool? = nil,
        systemFunctionKeyUsage: String = "unknown",
        voiceKeyCompatibilityWarning: String = "none",
        remoteConnected: Bool = false,
        remoteModel: String = "none",
        savedRemoteCount: Int = 0,
        selectedRemoteProfileID: String = "none",
        g9n9nBluetoothLogRecoveryEnabled: Bool = false,
        bluetoothLoggingProfileStatus: String = "unknown",
        virtualMicrophoneReady: Bool = false,
        audioOutputReady: Bool = false,
        audioStatusKey: String = "unknown",
        audioOutputVerified: Bool = false,
        voiceTool: String = "unselected",
        voiceShortcutName: String = "unknown",
        configuredVoiceKeyMode: String = "unknown",
        temporaryVoiceKeyMode: String? = nil,
        voiceTriggerEnabled: Bool = false,
        voiceShortcutStatusKey: String = "unknown",
        voiceFnTapModeEnabled: Bool = false,
        effectiveVoiceFnTapModeEnabled: Bool = false,
        voiceTapSessionEnabled: Bool = false,
        voiceTapSessionCleanupBlocked: Bool = false,
        voiceTapSessionRequiresCleanup: Bool = false,
        verifiedVoiceBindingSummary: String = "none",
        bypassInputSourceSwitching: Bool = false,
        voiceAutoStopMinutes: Int = VoiceAutoStopDuration.fiveMinutes.minutes,
        enabledApplicationIntegrations: [String] = [],
        corruptedSettingKeys: [String] = [],
        persistenceFailedSettingKeys: [String] = [],
        runtimeLogEnabled: Bool = true,
        runtimeLogAvailable: Bool,
        runtimeLogPath: String = AppLogger.shared.logURL.path,
        runtimeLogSizeBytes: Int64? = nil,
        runtimePermissionIssue: String = "none",
        runtimePermissionIssueUpdatedAt: Date? = nil,
        runtimePermissionDiagnosisTrigger: String = "none",
        connectionStatusKey: String = "unknown",
        hidStatusKey: String = "unknown",
        hidMappingMatchedServices: Int = 0,
        hidMappingApplied: Bool = false,
        hidVoiceKeyNeutralized: Bool = false,
        hidPowerKeySuppressed: Bool = false,
        hidLastApplyFailedVerification: Bool = false,
        generatedAt: Date = Date()
    ) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macosVersion = macosVersion
        self.architecture = architecture
        self.isRosetta = isRosetta
        self.appLanguage = appLanguage
        self.onboardingCompleted = onboardingCompleted
        self.onboardingCompletedVersion = onboardingCompletedVersion
        self.onboardingStep = onboardingStep
        self.bluetoothGranted = bluetoothGranted
        self.inputMonitoringGranted = inputMonitoringGranted
        self.accessibilityGranted = accessibilityGranted
        self.postEventAccessGranted = postEventAccessGranted ?? accessibilityGranted
        self.systemFunctionKeyUsage = systemFunctionKeyUsage
        self.voiceKeyCompatibilityWarning = voiceKeyCompatibilityWarning
        self.remoteConnected = remoteConnected
        self.remoteModel = remoteModel
        self.savedRemoteCount = savedRemoteCount
        self.selectedRemoteProfileID = selectedRemoteProfileID
        self.g9n9nBluetoothLogRecoveryEnabled = g9n9nBluetoothLogRecoveryEnabled
        self.bluetoothLoggingProfileStatus = bluetoothLoggingProfileStatus
        self.virtualMicrophoneReady = virtualMicrophoneReady
        self.audioOutputReady = audioOutputReady
        self.audioStatusKey = audioStatusKey
        self.audioOutputVerified = audioOutputVerified
        self.voiceTool = voiceTool
        self.voiceShortcutName = voiceShortcutName
        self.configuredVoiceKeyMode = configuredVoiceKeyMode
        self.temporaryVoiceKeyMode = temporaryVoiceKeyMode
        self.voiceTriggerEnabled = voiceTriggerEnabled
        self.voiceShortcutStatusKey = voiceShortcutStatusKey
        self.voiceFnTapModeEnabled = voiceFnTapModeEnabled
        self.effectiveVoiceFnTapModeEnabled = effectiveVoiceFnTapModeEnabled
        self.voiceTapSessionEnabled = voiceTapSessionEnabled
        self.voiceTapSessionCleanupBlocked = voiceTapSessionCleanupBlocked
        self.voiceTapSessionRequiresCleanup = voiceTapSessionRequiresCleanup
        self.verifiedVoiceBindingSummary = verifiedVoiceBindingSummary
        self.bypassInputSourceSwitching = bypassInputSourceSwitching
        self.voiceAutoStopMinutes = voiceAutoStopMinutes
        self.enabledApplicationIntegrations = enabledApplicationIntegrations
        self.corruptedSettingKeys = corruptedSettingKeys
        self.persistenceFailedSettingKeys = persistenceFailedSettingKeys
        self.runtimeLogEnabled = runtimeLogEnabled
        self.runtimeLogAvailable = runtimeLogAvailable
        self.runtimeLogPath = runtimeLogPath
        self.runtimeLogSizeBytes = runtimeLogSizeBytes
        self.runtimePermissionIssue = runtimePermissionIssue
        self.runtimePermissionIssueUpdatedAt = runtimePermissionIssueUpdatedAt
        self.runtimePermissionDiagnosisTrigger = runtimePermissionDiagnosisTrigger
        self.connectionStatusKey = connectionStatusKey
        self.hidStatusKey = hidStatusKey
        self.hidMappingMatchedServices = hidMappingMatchedServices
        self.hidMappingApplied = hidMappingApplied
        self.hidVoiceKeyNeutralized = hidVoiceKeyNeutralized
        self.hidPowerKeySuppressed = hidPowerKeySuppressed
        self.hidLastApplyFailedVerification = hidLastApplyFailedVerification
        self.generatedAt = generatedAt
    }

    @MainActor
    static func capture(
        appVersion: String,
        appBuild: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown",
        bluetoothGranted: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool,
        postEventAccessGranted: Bool,
        settings: AppSettings,
        model: BridgeAppModel,
        localization: LocalizationStore,
        logger: AppLogger = .shared,
        systemFunctionKeyUsage: OnboardingSystemFunctionKeyUsage = .current,
        generatedAt: Date = Date()
    ) -> SettingsDiagnosticSnapshot {
        let logURL = logger.logURL
        let logExists = FileManager.default.fileExists(atPath: logURL.path)
        var logSizeBytes: Int64?
        if logExists,
           let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? Int64 {
            logSizeBytes = size
        }

        let connectedProfiles = settings.remoteDeviceProfiles.filter {
            model.connectedRemoteProfileIDs.contains($0.id)
        }
        let selectedProfile = settings.remoteDeviceProfiles.first { $0.id == settings.selectedRemoteProfileID }
        let reportedProfiles = connectedProfiles.isEmpty ? selectedProfile.map { [$0] } ?? [] : connectedProfiles
        let remoteModelDesc = reportedProfiles.isEmpty ? localization.text("common.value.none") :
            reportedProfiles.map { profile in
                let info = profile.bluetoothIdentifier.flatMap { model.remoteDeviceInformation[$0] }
                let gain = profile.gainDB ?? settings.gainDB
                var fields = [
                    "model=\(profile.model.rawValue)", "profile=\(profile.id)",
                    "name=\(AppLogger.deviceName(profile.lastObservedSystemName))",
                    "peripheral=\(profile.bluetoothIdentifier?.uuidString ?? "unknown")",
                    "manufacturer=\((info?.manufacturerReading ?? .notRead).diagnosticValue)",
                    "modelNumber=\(info?.modelNumber ?? "unknown")",
                    "vidPid=\(info?.identityValue ?? "unknown")", "hid=\(info?.hidVersionValue ?? "unknown")",
                    "firmware=\(info?.firmwareRevision ?? "unknown")", "hardware=\(info?.hardwareRevision ?? "unknown")",
                    "software=\(info?.softwareRevision ?? "unknown")", "voice=\(info?.protocolVersion ?? "unknown")",
                    "gain=\(String(format: "%.1fdB", gain))",
                ]
                let descriptor = RemoteCatalog.descriptor(for: profile.model)
                if descriptor.supportsBluetoothLogKeyRecovery {
                    fields.append("hidInput=\(profile.effectiveHIDInputMode.rawValue)")
                }
                if descriptor.supportsSmartToggleVoiceButton {
                    fields.append("voiceButton=\(profile.effectiveVoiceButtonMode.rawValue)")
                }
                if profile.compatibleHIDBinding != nil {
                    fields.append("hidBinding=configured")
                }
                return fields.joined(separator: " ")
            }.joined(separator: " | ")

        let fnUsageValue: String = switch systemFunctionKeyUsage {
        case .available: "available"
        case .assigned: "assigned"
        case .unknown: "unknown"
        }
        let warningValue: String = switch model.voiceKeyCompatibilityWarning {
        case .karabiner: "karabiner"
        case .otherInputTool: "other_input_tool"
        case nil: "none"
        }
        let verifiedBindingSummary = settings.verifiedVoiceToolBinding.map { binding in
            [
                "tool=\(binding.tool.rawValue)",
                "shortcut=\(binding.shortcut.rawValue)",
                "gesture=\(binding.gestureMode.rawValue)",
                "source=\(binding.source.rawValue)",
                "state=\(binding.validationState.rawValue)",
            ].joined(separator: " ")
        } ?? "none"

        return SettingsDiagnosticSnapshot(
            appVersion: appVersion,
            appBuild: appBuild,
            macosVersion: FirstUseDiagnosticSnapshot.systemVersion,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            isRosetta: FirstUseDiagnosticSnapshot.runningUnderRosetta == "true",
            appLanguage: "\(settings.applicationLanguage.rawValue) (\(localization.locale.identifier))",
            onboardingCompleted: settings.isOnboardingComplete,
            onboardingCompletedVersion: settings.onboardingCompletedVersion,
            onboardingStep: settings.onboardingStep.rawValue,
            bluetoothGranted: bluetoothGranted,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            postEventAccessGranted: postEventAccessGranted,
            systemFunctionKeyUsage: fnUsageValue,
            voiceKeyCompatibilityWarning: warningValue,
            remoteConnected: model.isConnected,
            remoteModel: remoteModelDesc,
            savedRemoteCount: settings.remoteDeviceProfiles.count,
            selectedRemoteProfileID: settings.selectedRemoteProfileID?.uuidString ?? "none",
            g9n9nBluetoothLogRecoveryEnabled: settings.g9n9nBluetoothLogRecoveryEnabled,
            bluetoothLoggingProfileStatus: model.bluetoothLoggingProfileStatus.rawValue,
            virtualMicrophoneReady: BuddyMicrophoneDevicePolicy.device(in: model.audioDevices) != nil,
            audioOutputReady: model.isAudioOutputReady,
            audioStatusKey: model.audioStatus.key,
            audioOutputVerified: model.isAudioOutputVerified,
            voiceTool: settings.onboardingVoiceTool.rawValue,
            voiceShortcutName: settings.effectiveVoiceKeyMode.displayName(using: localization),
            configuredVoiceKeyMode: settings.voiceKeyMode.rawValue,
            temporaryVoiceKeyMode: settings.voiceShortcutState.secondaryShortcut?.rawValue,
            voiceTriggerEnabled: model.isVoiceTriggerEnabled,
            voiceShortcutStatusKey: model.voiceShortcutStatus.key,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            effectiveVoiceFnTapModeEnabled: settings.effectiveVoiceFnTapModeEnabled,
            voiceTapSessionEnabled: model.voiceFnTapSession.isEnabled,
            voiceTapSessionCleanupBlocked: model.voiceFnTapSession.releaseRecoveryBlocked,
            voiceTapSessionRequiresCleanup: model.voiceFnTapSession.requiresCleanupBeforeMapping,
            verifiedVoiceBindingSummary: verifiedBindingSummary,
            bypassInputSourceSwitching: settings.bypassInputSourceSwitching,
            voiceAutoStopMinutes: settings.voiceAutoStopDuration.minutes,
            enabledApplicationIntegrations: settings.enabledApplicationIntegrations.sorted(),
            corruptedSettingKeys: settings.corruptedSettingKeys,
            persistenceFailedSettingKeys: settings.persistenceFailedSettingKeys,
            runtimeLogEnabled: settings.diagnosticLoggingEnabled,
            runtimeLogAvailable: logExists,
            runtimeLogPath: logURL.path,
            runtimeLogSizeBytes: logSizeBytes,
            runtimePermissionIssue: model.runtimePermissionIssue?.diagnosticIdentifier ?? "none",
            runtimePermissionIssueUpdatedAt: model.runtimePermissionIssueUpdatedAt,
            runtimePermissionDiagnosisTrigger: model.runtimePermissionDiagnosisTrigger ?? "none",
            connectionStatusKey: model.connectionStatus.key,
            hidStatusKey: model.hidStatus.key,
            hidMappingMatchedServices: model.voiceFunctionMapper.matchedServiceCount,
            hidMappingApplied: model.voiceFunctionMapper.isApplied,
            hidVoiceKeyNeutralized: model.voiceFunctionMapper.isVoiceKeyNeutralized,
            hidPowerKeySuppressed: model.voiceFunctionMapper.isPowerKeySuppressed,
            hidLastApplyFailedVerification: model.voiceFunctionMapper.lastApplyFailedVerification,
            generatedAt: generatedAt
        )
    }

    var formattedLogSize: String {
        guard let bytes = runtimeLogSizeBytes else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func formattedList(_ values: [String]) -> String {
        values.isEmpty ? "none" : values.joined(separator: ", ")
    }

    var summary: String {
        let onboardingStatus = onboardingCompleted
            ? "已完成 (Completed, v\(onboardingCompletedVersion))"
            : "未完成 (Incomplete, step=\(onboardingStep))"
        let lines: [String] = [
            "### Remote Buddy 运行环境与诊断信息 / Runtime Diagnostics",
            "- **应用版本 / App Version:** \(appVersion) (Build \(appBuild))",
            "- **系统版本 / macOS:** \(macosVersion) (\(architecture)\(isRosetta ? ", Rosetta" : ""))",
            "- **界面语言 / App Language:** \(appLanguage)",
            "- **引导向导 / Onboarding:** \(onboardingStatus)",
            "- **生成时间 / Generated At:** \(Self.timestamp(generatedAt))",
            "",
            "#### 系统权限状态 / Permissions",
            "- 蓝牙 / Bluetooth: \(bluetoothGranted ? "已授权 (Granted)" : "未授权 (Denied)")",
            "- 输入监控 / Input Monitoring: \(inputMonitoringGranted ? "已授权 (Granted)" : "未授权 (Denied)")",
            "- 辅助功能 / Accessibility: \(accessibilityGranted ? "已授权 (Granted)" : "未授权 (Denied)")",
            "- 全局按键注入 / Post Event Access: \(postEventAccessGranted ? "已授权 (Granted)" : "受限或未授权 (Denied/Restricted)")",
            "- 运行时权限诊断 / Runtime Issue: \(runtimePermissionIssue)",
            "- 权限诊断触发来源 / Permission Diagnosis Trigger: \(runtimePermissionDiagnosisTrigger)",
            "- 权限诊断更新时间 / Permission Issue Updated At: \(runtimePermissionIssueUpdatedAt.map(Self.timestamp) ?? "none")",
            "- 系统 Fn 键占用 / System Fn Key Usage: \(systemFunctionKeyUsage)",
            "- 语音快捷键兼容提示 / Voice Shortcut Warning: \(voiceKeyCompatibilityWarning)",
            "",
            "#### 设备与驱动 / Devices & Drivers",
            "- 遥控器连接 / Remote Connected: \(remoteConnected ? "已连接 (Yes)" : "未连接 (No)") [\(remoteModel)]",
            "- 已配置遥控器 / Saved Remotes: \(savedRemoteCount) (selected=\(selectedRemoteProfileID))",
            "- G9N9N 蓝牙日志恢复 / G9N9N BTLE Log Recovery: \(g9n9nBluetoothLogRecoveryEnabled ? "已开启 (Enabled)" : "已关闭 (Disabled)") (profile=\(bluetoothLoggingProfileStatus))",
            "- 虚拟麦克风驱动 / Virtual Mic Driver: \(virtualMicrophoneReady ? "已就绪 (Ready)" : "未就绪 (Not Ready)")",
            "- 音频输出 / Audio Output: \(audioOutputReady ? "已就绪 (Ready)" : "未就绪 (Not Ready)") (status=\(audioStatusKey), verified=\(audioOutputVerified))",
            "- 蓝牙连接状态 / Bluetooth Connection Status: \(connectionStatusKey)",
            "- 按键映射状态 / Button Mapping Status: \(hidStatusKey) (matched_services=\(hidMappingMatchedServices), applied=\(hidMappingApplied), voice_neutralized=\(hidVoiceKeyNeutralized), power_suppressed=\(hidPowerKeySuppressed), verification_failed=\(hidLastApplyFailedVerification))",
            "",
            "#### 配置与集成 / Configuration",
            "- 语音工具 / Voice Tool: \(voiceTool)",
            "- 语音快捷键 / Voice Shortcut: \(voiceShortcutName) (configured=\(configuredVoiceKeyMode), temporary=\(temporaryVoiceKeyMode ?? "none"), trigger_active=\(voiceTriggerEnabled), status=\(voiceShortcutStatusKey))",
            "- 点按热键模式 / Tap Hotkey Mode: \(voiceFnTapModeEnabled ? "已开启 (Enabled)" : "未开启 (Not Enabled)") (effective=\(effectiveVoiceFnTapModeEnabled), session_enabled=\(voiceTapSessionEnabled), cleanup_blocked=\(voiceTapSessionCleanupBlocked), cleanup_pending=\(voiceTapSessionRequiresCleanup))",
            "- 已验证工具绑定 / Verified Voice Binding: \(verifiedVoiceBindingSummary)",
            "- 全局快捷键直通 / Bypass Input Source Switch: \(bypassInputSourceSwitching ? "已开启 (Enabled)" : "已关闭 (Disabled)")",
            "- 自动停麦上限 / Voice Auto-Stop: \(voiceAutoStopMinutes) min",
            "- 已启用应用集成 / App Integrations: \(Self.formattedList(enabledApplicationIntegrations))",
            "- 配置健康状态 / Settings Health: corrupted=\(Self.formattedList(corruptedSettingKeys)), persistence_failed=\(Self.formattedList(persistenceFailedSettingKeys))",
            "",
            "#### 诊断日志 / Runtime Logs",
            "- 日志记录状态 / Logging Enabled: \(runtimeLogEnabled ? "已开启 (Enabled)" : "已关闭 (Disabled)")",
            "- 日志文件状态 / Log Available: \(runtimeLogAvailable ? "存在 (\(formattedLogSize))" : "未找到 (Not Found)")",
            "- 本地路径 / Log Path: \(runtimeLogPath)"
        ]
        return lines.joined(separator: "\n")
    }

    var auditLog: String {
        "SETTINGS DIAGNOSTICS copied app_version=\(appVersion) " +
            "macos=\(macosVersion) arch=\(architecture) " +
            "bluetooth=\(bluetoothGranted) " +
            "input_monitoring=\(inputMonitoringGranted) " +
            "accessibility=\(accessibilityGranted) " +
            "post_event=\(postEventAccessGranted) " +
            "remote_connected=\(remoteConnected) " +
            "remote_model=\(remoteModel) " +
            "voice_tool=\(voiceTool) " +
            "voice_key=\(configuredVoiceKeyMode) " +
            "tap_mode=\(voiceFnTapModeEnabled)"
    }
}

enum RemoteBatteryPresentationPolicy {
    static func shouldShowBattery(
        model: RemoteModel,
        level: Int?,
        powerState: RemotePowerState?
    ) -> Bool {
        switch RemoteCatalog.descriptor(for: model).batteryVisibility {
        case .always:
            return true
        case .whenLevelKnown:
            return level != nil
        case .whenLevelKnownOrCharging:
            return level != nil || powerState == .charging || powerState == .externalPower
        }
    }
}

enum SettingsPageBehavior {
    static let sidebarWidth: CGFloat = 108
    static let sidebarDividerWidth: CGFloat = 1
    static var contentLeadingInset: CGFloat { sidebarWidth + sidebarDividerWidth }

    static let sidebarTopDragHeight: CGFloat = 5

    static let sidebarSectionGroups: [[SettingsSection]] = [
        [.general, .permissions, .connection, .integration],
        [.mapping, .applicationIntegration],
        [.about],
    ]
    static let sidebarSectionOrder = sidebarSectionGroups.flatMap { $0 }

    static func sidebarSections() -> [SettingsSection] {
        sidebarSectionOrder
    }

    static func initialSection(requestedSection: SettingsSection?) -> SettingsSection {
        requestedSection ?? sidebarSectionOrder.first ?? .about
    }

    @MainActor static func beginDeviceSetup(settings: AppSettings) {
        settings.preserveCompletedOnboarding(returnSection: .connection)
        settings.resetVoiceShortcutToPrimary()
        settings.onboardingPurpose = settings.canDismissOnboarding ? .addDevice : .initialSetup
        settings.discardOnboardingVoiceTrial()
        settings.onboardingDevice = nil
        settings.onboardingControlSource = .unselected
        settings.onboardingRemoteAvailability = .unselected
        settings.onboardingCompletedVersion = 0
        settings.setOnboardingStep(.permissions)
    }

    @MainActor static func beginIntegrationSetup(tool: OnboardingVoiceTool, settings: AppSettings) {
        settings.synchronizeOnboardingRemoteWithSelectedProfile()
        settings.preserveCompletedOnboarding(returnSection: .integration)
        settings.resetVoiceShortcutToPrimary()
        settings.discardOnboardingVoiceTrial()
        settings.onboardingPurpose = settings.canDismissOnboarding && settings.onboardingControlSource != .unselected
            ? .integration : .initialSetup
        settings.onboardingCompletedVersion = 0
        settings.setOnboardingVoiceTool(tool)
        settings.setOnboardingStep(.permissions)
    }

    static func showsReconnectAction(for profile: RemoteDeviceProfile) -> Bool {
        profile.bluetoothIdentifier != nil
    }

    static func visibleSection(for requestedSection: SettingsSection) -> SettingsSection {
        requestedSection
    }

    static func showsUpdateBadge(
        for section: SettingsSection,
        hasUnseenUpdate: Bool
    ) -> Bool {
        section == .about && hasUnseenUpdate
    }

    static func marksUpdateAsSeen(whenSelecting section: SettingsSection) -> Bool {
        section == .about
    }

    static func permissionAction(
        for permission: SettingsPermissionKind,
        isGranted: Bool
    ) -> SettingsPermissionAction {
        switch permission {
        case .bluetooth:
            .openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        case .inputMonitoring:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )
                : .request
        case .accessibility:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )
                : .request
        }
    }

    static func perform(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void,
        openSystemSettings: (String) -> Void
    ) {
        switch action {
        case .request:
            requestPermission()
        case let .openSystemSettings(url):
            openSystemSettings(url)
        }
    }

    static func copyDiagnosticSummary(
        _ snapshot: SettingsDiagnosticSnapshot,
        writeToPasteboard: (String) -> Void,
        writeAuditLog: (String) -> Void
    ) {
        writeToPasteboard(snapshot.summary)
        writeAuditLog(snapshot.auditLog)
    }
}


enum PermissionVisualState {
    case granted
    case pending

    @MainActor
    func title(using localization: LocalizationStore) -> String {
        switch self {
        case .granted: return localization.text("permission.status.enabled")
        case .pending: return localization.text("permission.status.pending")
        }
    }

    var tint: Color {
        switch self {
        case .granted: return .green
        case .pending: return .orange
        }
    }
}

struct ShortcutEditingTarget: Identifiable, Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger

    var id: String { "\(button.rawValue)-\(trigger.rawValue)" }
}

struct ShortcutCaptureFeedback: Equatable {
    enum Result: Equatable {
        case succeeded
        case failed(ShortcutCaptureStartFailure)
    }

    let contextID: String
    let result: Result
}

enum CustomApplicationLearningState: Equatable {
    case recording
    case succeeded
    case failed
    case applicationMissing
    case openFailed

    var messageKey: String {
        switch self {
        case .recording: return "custom_application.accessibility.learning"
        case .succeeded: return "custom_application.accessibility.learn_succeeded"
        case .failed: return "custom_application.accessibility.learn_failed"
        case .applicationMissing: return "custom_application.error.not_installed"
        case .openFailed: return "custom_application.error.open_failed"
        }
    }

    var tint: Color {
        switch self {
        case .recording: return .orange
        case .succeeded: return .green
        case .failed, .applicationMissing, .openFailed: return .red
        }
    }

    var systemImage: String {
        switch self {
        case .recording: return "timer"
        case .succeeded: return "checkmark.circle.fill"
        case .failed, .applicationMissing, .openFailed: return "exclamationmark.triangle.fill"
        }
    }
}

enum MappingActionFilter: String, CaseIterable, Identifiable {
    case directPassthrough
    case basicKeys
    case systemAndMedia
    case applications
    case commonPhrases
    case custom

    var id: String { rawValue }

    static func visibleCases(for button: RemoteButton? = nil, trigger: ButtonTrigger? = nil) -> [Self] {
        if let button, button.supportsDirectPassthrough, trigger == nil || trigger == .singleClick {
            return [.directPassthrough, .basicKeys, .systemAndMedia, .applications, .commonPhrases, .custom]
        }
        return [.basicKeys, .systemAndMedia, .applications, .commonPhrases, .custom]
    }

    static var visibleCases: [Self] {
        [.basicKeys, .systemAndMedia, .applications, .commonPhrases, .custom]
    }

    var localizationKey: String {
        switch self {
        case .directPassthrough: return ButtonActionCategory.directPassthrough.localizationKey
        case .basicKeys: return ButtonActionCategory.basicKeys.localizationKey
        case .systemAndMedia: return ButtonActionCategory.systemAndMedia.localizationKey
        case .applications: return ButtonActionCategory.applications.localizationKey
        case .commonPhrases: return ButtonActionCategory.commonPhrases.localizationKey
        case .custom: return ButtonActionCategory.custom.localizationKey
        }
    }

    var category: ButtonActionCategory {
        switch self {
        case .directPassthrough: return .directPassthrough
        case .basicKeys: return .basicKeys
        case .systemAndMedia: return .systemAndMedia
        case .applications: return .applications
        case .commonPhrases: return .commonPhrases
        case .custom: return .custom
        }
    }

    init(category: ButtonActionCategory) {
        switch category {
        case .directPassthrough: self = .directPassthrough
        case .basicKeys: self = .basicKeys
        case .systemAndMedia: self = .systemAndMedia
        case .applications: self = .applications
        case .commonPhrases: self = .commonPhrases
        case .custom: self = .custom
        }
    }
}

enum SettingsPermissionRefreshTrigger: Equatable {
    case initialAppear
    case sectionChange
    case voiceToolChange
    case applicationDidBecomeActive
    case polling

    var includesIntegrationAvailability: Bool {
        self != .polling
    }
}

enum SettingsPermissionPollingPolicy {
    static func needsPolling(
        bluetoothGranted: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool,
        postEventAccessGranted: Bool,
        hasRuntimeIssue: Bool
    ) -> Bool {
        !(bluetoothGranted && inputMonitoringGranted && accessibilityGranted && postEventAccessGranted) ||
            hasRuntimeIssue
    }
}
