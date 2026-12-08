import Foundation

extension BridgeAppModel {
    func observeRemoteHIDIdentity(_ bridge: BluetoothRemoteBridge) {
        bridge.onDeviceInformationUpdate = { [weak self, weak bridge] in
            guard let self, let bridge, let identifier = bridge.deviceIdentifier else { return }
            self.remoteDeviceInformation[identifier] = bridge.deviceInformation
        }
        bridge.onHIDIdentityUpdate = { [weak self, weak bridge] in
            guard let self, let bridge else { return }
            self.learnSelectedRemoteHIDIdentity(bridge)
        }
    }

    func learnSelectedRemoteHIDIdentity(_ bridge: BluetoothRemoteBridge) {
        // BLE readiness includes the adapter's model and capability validation.
        guard case .ready = bridge.state,
              let profileID = remoteProfileID(for: bridge),
              let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              let fallbackIdentity = RemoteCatalog.descriptor(for: profile.model).standardHIDIdentity
        else { return }
        let identity = bridge.reportedHIDIdentity ?? fallbackIdentity
        if !identity.isStandard {
            guard !settings.isOnboardingComplete, settings.selectedRemoteProfileID == profileID,
                  settings.onboardingStep == .remote || settings.onboardingStep == .controls,
                  Self.canLearnHIDIdentity(model: profile.model, source: settings.onboardingControlSource)
            else { return }
        }
        let unboundCandidates = availableCandidatesExcludingOtherProfiles(for: profileID)
        guard let candidate = Self.resolveHIDCandidate(
            forModel: profile.model,
            identity: identity,
            expectedName: bridge.currentSystemDeviceName(),
            availableCandidates: unboundCandidates,
            boundFingerprints: []
        ) else { return }
        if bridge.deviceInformation.hidVersion == nil,
           let hidVersion = RemoteHIDIdentity.readVersionNumber(forFingerprint: candidate.binding.fingerprint) {
            bridge.deviceInformation.hidVersion = hidVersion
            AppLogger.shared.write(
                "REMOTE HID version_observed hid_version=\(String(format: "0x%04X", hidVersion)) source=iohid"
            )
        }
        bindCompatibleRemote(candidate, profileID: profileID, select: false)
    }

    private func availableCandidatesExcludingOtherProfiles(for profileID: UUID) -> [RemoteHIDCandidate] {
        let otherBoundFingerprints = Set(
            settings.remoteDeviceProfiles
                .filter { $0.id != profileID }
                .compactMap(\.hidFingerprint)
        )
        return RemoteHIDCandidate.available().filter { !otherBoundFingerprints.contains($0.id) }
    }

    static func resolveHIDCandidate(
        forModel model: RemoteModel,
        identity: RemoteHIDIdentity,
        expectedName: String?,
        availableCandidates: [RemoteHIDCandidate],
        boundFingerprints: Set<String>
    ) -> RemoteHIDCandidate? {
        let unboundCandidates = availableCandidates.filter { !boundFingerprints.contains($0.id) }
        if let matched = RemoteHIDCandidate.identified(
            identity: identity,
            expectedName: expectedName,
            among: unboundCandidates
        ) {
            return matched
        }
        // When a remote's macOS Bluetooth name differs from its HID name
        // (or has not resolved yet), fall back to a unique unbound standard candidate.
        let descriptor = RemoteCatalog.descriptor(for: model)
        guard descriptor.allowsHIDIdentityFallbackWithoutNameMatch,
              descriptor.standardHIDIdentity == identity else {
            return nil
        }
        let standardMatches = RemoteHIDCandidate.unambiguous(unboundCandidates).filter {
            $0.binding.identity == identity
        }
        return standardMatches.count == 1 ? standardMatches.first : nil
    }

    static func canLearnHIDIdentity(model: RemoteModel, source: OnboardingControlSource) -> Bool {
        let descriptor = RemoteCatalog.descriptor(for: model)
        return descriptor.protocolFamily != nil && descriptor.controlSource == source
    }

    static func showsManualCompatibleHIDPicker(model: RemoteModel, source: OnboardingControlSource) -> Bool {
        RemoteCatalog.descriptor(for: model).showsManualCompatibleHIDPicker &&
            canLearnHIDIdentity(model: model, source: source)
    }

    @discardableResult
    func bindCompatibleRemote(_ candidate: RemoteHIDCandidate, profileID: UUID, select: Bool = true) -> Bool {
        guard let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              settings.allowsSetupCandidate(hidFingerprint: candidate.id, model: profile.model),
              let identifier = profile.bluetoothIdentifier,
              let bridge = connections.bridges[identifier], case .ready = bridge.state else { return false }
        let descriptor = RemoteCatalog.descriptor(for: profile.model)
        guard !profile.model.isATVVRemote || bridge.identifiedModel == profile.model,
              !candidate.binding.identity.isStandard || descriptor.standardHIDIdentity == candidate.binding.identity,
              RemoteHIDCandidate.available().contains(candidate),
              !isStreaming, !voiceKeyLatch.isHeld,
              !voiceTapSession.requiresCleanupBeforeMapping else { return false }
        guard settings.bindCompatibleHID(candidate.binding, to: profileID) else {
            return settings.remoteDeviceProfiles.contains {
                $0.id == profileID && $0.hidFingerprint == candidate.id &&
                    ($0.compatibleHIDBinding == candidate.binding || candidate.binding.identity.isStandard)
            }
        }
        if select { selectRemoteProfile(profileID) }
        if started { applyHIDSettings() }
        AppLogger.shared.write(
            "REMOTE HID binding_saved custom_identity=\(!candidate.binding.identity.isStandard) " +
                String(format: "vid=%04X pid=%04X", candidate.binding.identity.vendorID, candidate.binding.identity.productID)
        )
        return true
    }
}
