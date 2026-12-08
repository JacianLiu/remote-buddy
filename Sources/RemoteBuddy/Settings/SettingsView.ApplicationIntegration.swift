import SwiftUI

extension SettingsView {
    var applicationIntegrationPage: some View {
        settingsPage {
            PageHeader(
                title: localization.text("application_integration.title"),
                linkTitle: localization.text("application_integration.faq_link"),
                linkDestination: AppLinks.applicationIntegrationFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "application-integration.faq-link"
            )
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(localization.text("application_integration.introduction"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(localization.text("application_integration.voice_key_note"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !accessibilityGranted {
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(localization.text("application_integration.permission.missing"),
                                  systemImage: "exclamationmark.shield")
                            Button(localization.text("application_integration.permission.open")) {
                                model.openPrivacyPane("Privacy_Accessibility")
                            }
                        }
                    }
                }
                if let status = model.applicationIntegrationStatus {
                    Text(localization.text(ApplicationIntegrationStatus.messageKey(status)))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    Text(localization.text("application_integration.supported")).font(.headline)
                    Spacer()
                    Button(localization.text("application_integration.enable_all")) {
                        settings.setAllApplicationIntegrations(enabled: true)
                    }
                    .disabled(ApplicationIntegration.allCases.allSatisfy(settings.isApplicationIntegrationEnabled))
                    Button(localization.text("application_integration.disable_all")) {
                        settings.setAllApplicationIntegrations(enabled: false)
                    }
                    .disabled(settings.enabledApplicationIntegrations.isEmpty)
                }
                ForEach(AppIntegrationCatalog.sortedDefinitions(using: localization), id: \.id) { definition in
                    let application = definition.integration
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                let name = definition.displayName(using: localization)
                                Text(name).font(.headline)
                                Spacer()
                                Toggle(name, isOn: Binding(
                                    get: { settings.isApplicationIntegrationEnabled(application) },
                                    set: { settings.setApplicationIntegration(application, enabled: $0) }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .accessibilityLabel(name)
                            }
                            Text(localization.text(definition.detailKey))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Label(localization.text("application_integration.accessibility_help"), systemImage: "accessibility")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
