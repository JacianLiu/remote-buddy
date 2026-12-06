import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    @ViewBuilder
    var remoteContent: some View {
        switch settings.onboardingControlMethod {
        case .physicalRemote:
            physicalRemoteContent
        case .unselected:
            remoteAvailabilityContent
        }
    }

    private func learnSelectedHIDIdentity() {
        guard selectedControlConnected, let profile = settings.selectedRemoteProfile,
              BridgeAppModel.canLearnHIDIdentity(model: profile.model, source: settings.onboardingControlSource) else { return }
        if let bridge = model.selectedBluetoothBridge { model.learnSelectedRemoteHIDIdentity(bridge) }
    }

    private var physicalRemoteContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            onboardingTitle("onboarding.remote.title")
            Text(verbatim: localization.text("onboarding.remote.detail"))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            let profiles = model.onboardingRemoteProfiles
            if !profiles.isEmpty {
                Picker(localization.text("onboarding.remote.choose_device"), selection: Binding(
                    get: { profiles.contains(where: { $0.id == settings.selectedRemoteProfileID }) ? settings.selectedRemoteProfileID : nil },
                    set: { if let id = $0 { model.selectRemoteProfile(id) } }
                )) {
                    Text(localization.text("onboarding.remote.choose_device")).tag(Optional<UUID>.none)
                    ForEach(profiles) { profile in
                        Text(model.systemDeviceName(for: profile) ?? localization.text(profile.model.localizationKey))
                            .tag(Optional(profile.id))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(localization.text(physicalRemotePairingKeys.title))
                    .font(.system(size: 14, weight: .semibold))

                Label {
                    Text(localization.text(physicalRemotePairingKeys.firstStep))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "1.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }

                Label {
                    Text(localization.text(physicalRemotePairingKeys.secondStep))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "2.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }

                if let thirdStep = physicalRemotePairingKeys.thirdStep {
                    Label {
                        Text(localization.text(thirdStep))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "3.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .font(.system(size: 12))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
            }

            let connectionPresentation = physicalRemoteConnectionStatusPresentation
            statusCard(
                icon: connectionPresentation.icon,
                title: connectionPresentation.title,
                detail: connectionPresentation.detail,
                isComplete: selectedControlConnected,
                pendingColor: connectionPresentation.pendingColor,
                compact: true
            )

            statusCard(
                icon: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                    ? "exclamationmark.triangle.fill"
                    : observedRemoteButtons.isEmpty
                        ? "button.programmable"
                        : "checkmark.circle.fill",
                title: localization.text(
                    remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                        ? "onboarding.remote.voice_button_mistake.title"
                        : observedRemoteButtons.isEmpty
                            ? "onboarding.remote.button_waiting"
                            : "onboarding.remote.button_received"
                ),
                detail: physicalRemoteButtonStatusDetail,
                isComplete: !observedRemoteButtons.isEmpty,
                pendingColor: remoteInputDiagnostic.shouldShowVoiceButtonCorrection ? .orange : nil,
                compact: true
            )

            if shouldShowChromecastBluetoothLogRecoveryCard {
                chromecastBluetoothLogRecoveryCard
            }

            if shouldShowSecureInputWarning {
                secureInputWarningCard
            }

            if !selectedControlConnected {
                openBluetoothSettingsButton
            }
        }
        .onAppear {
            model.selectOnboardingRemoteIfNeeded()
            learnSelectedHIDIdentity()
        }
        .onChange(of: settings.selectedRemoteProfileID) { _, _ in
            chromecastBluetoothLogCardExpanded = false
            learnSelectedHIDIdentity()
        }
        .onChange(of: selectedControlConnected) { _, connected in
            if connected { learnSelectedHIDIdentity() }
        }
        .onChange(of: model.onboardingRemoteProfiles.map(\.id)) { _, _ in
            model.selectOnboardingRemoteIfNeeded()
        }
    }

    private var physicalRemoteConnectionStatusPresentation: (
        icon: String,
        title: String,
        detail: String,
        pendingColor: Color?
    ) {
        if selectedControlConnected {
            let baseDetail = localization.text("onboarding.remote.connected_detail")
            let hardwareDetail = settings.selectedRemoteProfile?.bluetoothIdentifier
                .flatMap { model.remoteDeviceInformation[$0] }?
                .conciseHardwareSummary(using: localization)
            return (
                "checkmark.circle.fill",
                localization.text("onboarding.remote.connected"),
                hardwareDetail.map { "\(baseDetail)\n\($0)" } ?? baseDetail,
                nil
            )
        }
        if !observedRemoteButtons.isEmpty {
            return (
                "dot.radiowaves.left.and.right",
                localization.text("onboarding.remote.hid_connected"),
                localization.text("onboarding.remote.hid_connected_detail"),
                nil
            )
        }
        switch model.runtimePermissionIssue {
        case .permissionDesynced:
            let canOfferRelaunch = model.canRelaunchApplication && interactionProbe == nil
            return (
                "exclamationmark.triangle.fill",
                localization.text("onboarding.remote.permission_desync.title"),
                localization.text(
                    canOfferRelaunch
                        ? "onboarding.remote.permission_desync.detail.with_restart"
                        : "onboarding.remote.permission_desync.detail"
                ),
                .orange
            )
        case .bluetoothPermissionDenied:
            return (
                "exclamationmark.triangle.fill",
                localization.text("onboarding.remote.bluetooth_denied.title"),
                localization.text("onboarding.remote.bluetooth_denied.detail"),
                .orange
            )
        case .inputMonitoringPermissionDenied:
            return (
                "exclamationmark.triangle.fill",
                localization.text("onboarding.remote.input_not_permitted.title"),
                localization.text("onboarding.remote.input_not_permitted.detail"),
                .orange
            )
        case let .bluetoothUnavailable(statusKey):
            return (
                "exclamationmark.triangle.fill",
                LocalizedMessage(statusKey).text(using: localization),
                localization.text("onboarding.remote.bluetooth_unavailable.detail"),
                .orange
            )
        case .postEventAccessRestricted, nil:
            return (
                "dot.radiowaves.left.and.right",
                localization.text("onboarding.remote.searching"),
                localization.text("onboarding.remote.searching_detail"),
                nil
            )
        }
    }

    private var physicalRemoteButtonStatusDetail: String {
        if settings.onboardingControlSource == .chromecastRemote || settings.onboardingControlSource == .googleStreamerRemote {
            if chromecastSingleKeyObserved {
                let fullReadyKey = settings.onboardingControlSource == .googleStreamerRemote
                    ? "onboarding.remote.google_streamer.full_ready_detail"
                    : "onboarding.remote.chromecast.full_ready_detail"
                let key = settings.hidInputMode(for: settings.selectedRemoteProfileID) == .bluetoothLogRecovery
                    ? "onboarding.remote.chromecast.btle_log_ready_detail"
                    : fullReadyKey
                return localization.text(key)
            }
            if observedRemoteButtons.isEmpty && !remoteInputDiagnostic.shouldShowVoiceButtonCorrection {
                return localization.text("onboarding.remote.chromecast.single_waiting_detail")
            }
        }
        let instructionKey = remoteInputDiagnostic.shouldShowVoiceButtonCorrection
            ? "onboarding.remote.voice_button_mistake.detail"
            : observedRemoteButtons.isEmpty
                ? "onboarding.remote.button_waiting_detail"
                : "onboarding.remote.button_detail"
        return localization.text(instructionKey)
    }

    private var shouldShowChromecastBluetoothLogRecoveryCard: Bool {
        ChromecastOnboardingDetection.shouldShowBluetoothLogRecoveryCard(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            singleKeyObserved: chromecastSingleKeyObserved
        )
    }

    private var chromecastBluetoothLogRecoveryCard: some View {
        let isExpanded = chromecastBluetoothLogCardExpanded || settings.g9n9nBluetoothLogRecoveryEnabled
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                chromecastBluetoothLogCardExpanded = !isExpanded
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text(localization.text("onboarding.remote.chromecast.btle_log_disclosure"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                let promptKey = settings.onboardingControlSource == .googleStreamerRemote
                    ? "onboarding.remote.google_streamer.btle_log_prompt"
                    : "onboarding.remote.chromecast.btle_log_prompt"
                Text(localization.text(promptKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                G9N9NBluetoothLoggingSection(model: model, settings: settings)

                if settings.g9n9nBluetoothLogRecoveryEnabled,
                   selectedControlConnected,
                   let profile = settings.selectedRemoteProfile,
                   profile.model.isGoogleRemote,
                   profile.hidFingerprint == nil,
                   profile.bluetoothIdentifier == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(localization.text("g9n9n.btle_log.hid_binding_missing"))
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button(localization.text("remote.hid_binding.open")) {
                            hidBindingProfile = profile
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                    }
                }

                Link(
                    localization.text("connection.g9n9n.compatibility_doc_link"),
                    destination: AppLinks.g9n9nCompatibilityGuide(for: localization.locale)
                )
                .font(.system(size: 12))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        }
    }

    var shouldShowSecureInputWarning: Bool {
        OnboardingSecureInputPolicy.shouldShowWarning(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: settings.onboardingStep == .controls
                ? !testedControlButtons.isEmpty
                : !observedRemoteButtons.isEmpty,
            secureInputActive: secureInputActive,
            waitStartedAtUptime: secureInputWaitStartedAtUptime,
            nowUptime: ProcessInfo.processInfo.systemUptime
        )
    }

    var secureInputWarningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: 32, height: 32)
                    .background(Color.orange.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: localization.text("onboarding.secure_input.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: localization.text("onboarding.secure_input.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                onboardingActionButton(id: "secure-input.recheck") {
                    recheckSecureInput()
                } label: {
                    Text(verbatim: localization.text("onboarding.secure_input.recheck"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)

                Text(verbatim: localization.text("onboarding.secure_input.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private var openBluetoothSettingsButton: some View {
        onboardingActionButton(id: "bluetooth.settings.open") {
            openBluetoothSettings()
        } label: {
            Text(verbatim: localization.text("onboarding.remote.open_bluetooth"))
        }
            .buttonStyle(.bordered)
    }
}
