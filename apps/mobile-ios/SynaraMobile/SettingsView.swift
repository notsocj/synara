import SwiftUI
import SynaraKit

/// The phone's settings: the link to the Mac, a few of Synara's Mac settings, which usage
/// shows in the sidebar, and unpairing.
struct SettingsView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @AppStorage(UsagePrefs.hiddenKey) private var hiddenUsage = ""
  @State private var isConfirmingUnpair = false
  @State private var isRefreshingUsage = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      List {
        Section("Appearance") {
          AppearancePicker()
        }
        .listRowBackground(Theme.surface)
        macSection
        synaraSection
        usageSection
        aboutSection
        Section {
          Button("Unpair This iPhone", role: .destructive) { isConfirmingUnpair = true }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Theme.surface)
      }
      // A white "on" track would hide the white knob.
      .toggleStyle(SwitchToggleStyle(tint: Theme.success))
      .scrollContentBackground(.hidden)
      .background(Theme.background)
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }.fontWeight(.semibold)
        }
      }
      .confirmsUnpair($isConfirmingUnpair) {
        dismiss()
        app.unpair()
      }
    }
    .tint(Theme.foreground)
  }

  // MARK: Sections

  private var macSection: some View {
    Section {
      LabeledContent {
        HStack(spacing: 8) {
          statusDot
          Text(statusText).foregroundStyle(Theme.muted)
        }
      } label: {
        Label { Text("Status") } icon: { SolarIcon("monitor", size: 20) }
      }
      if let pairing = PairingStore.load() {
        LabeledContent("Address") {
          Text(verbatim: "\(pairing.host):\(pairing.port)")
            .foregroundStyle(Theme.muted)
            .monospacedDigit()
            .textSelection(.enabled)
        }
      }
      Button {
        Task { await app.connect() }
      } label: {
        Label { Text("Reconnect") } icon: { SolarIcon("refresh", size: 20) }
      }
      .disabled(app.status == .connecting)
    } header: {
      Text("Mac")
    } footer: {
      Text("Your iPhone reaches Synara over Tailscale. Both devices need it on.")
    }
    .listRowBackground(Theme.surface)
  }

  @ViewBuilder private var synaraSection: some View {
    Section {
      if let settings = app.macSettings {
        Picker(selection: binding(settings.keepAwakeMode) { ["keepAwakeMode": .string($0)] }) {
          Text("Off").tag("off")
          Text("While agents work").tag("agent")
          Text("Always").tag("always")
        } label: {
          Label { Text("Keep Mac awake") } icon: { SolarIcon("sun", size: 20) }
        }
        Toggle(isOn: binding(settings.autoResumeAfterUsageLimits) { ["autoResumeAfterUsageLimits": .bool($0)] }) {
          Label { Text("Resume after usage limits") } icon: { SolarIcon("refresh", size: 20) }
        }
      } else {
        HStack {
          Text("Loading…").foregroundStyle(Theme.muted)
          Spacer()
          ProgressView().tint(Theme.muted)
        }
      }
      if let error {
        Text(error).font(.footnote).foregroundStyle(Theme.danger)
      }
    } header: {
      Text("Synara on your Mac")
    } footer: {
      Text("A sleeping Mac can't answer your phone. These change Synara's settings on the Mac.")
    }
    .listRowBackground(Theme.surface)
  }

  private var usageSection: some View {
    Section {
      let hidden = UsagePrefs.hidden(hiddenUsage)
      ForEach(app.readyUsage) { snapshot in
        Toggle(
          app.account(snapshot.id)?.name ?? snapshot.provider,
          isOn: Binding(
            get: { !hidden.contains(snapshot.id) },
            set: { hiddenUsage = UsagePrefs.toggled(hiddenUsage, snapshot.id, visible: $0) }))
      }
      Button {
        isRefreshingUsage = true
        Task {
          await app.refreshUsage(force: true)
          isRefreshingUsage = false
        }
      } label: {
        HStack {
          Label { Text("Refresh Usage") } icon: { SolarIcon("usage", size: 20) }
          Spacer()
          if isRefreshingUsage { ProgressView().tint(Theme.muted) }
        }
      }
      .disabled(isRefreshingUsage || app.status != .connected)
    } header: {
      Text("Usage in sidebar")
    } footer: {
      Text("Usage updates every minute while you're connected.")
    }
    .listRowBackground(Theme.surface)
  }

  private var aboutSection: some View {
    Section("About") {
      LabeledContent("Version") {
        Text(Self.version).foregroundStyle(Theme.muted)
      }
    }
    .listRowBackground(Theme.surface)
  }

  // MARK: Helpers

  private var statusText: String {
    switch app.status {
    case .connected: "Connected"
    case .connecting, .unpaired: "Connecting…"
    case .failed: "Not connected"
    }
  }

  @ViewBuilder private var statusDot: some View {
    switch app.status {
    case .connected: Circle().fill(Theme.success).frame(width: 8, height: 8)
    case .connecting, .unpaired: PulseDot(color: Theme.warning, size: 8)
    case .failed: Circle().fill(Theme.danger).frame(width: 8, height: 8)
    }
  }

  /// A control bound to a Mac setting: it writes the change to the Mac, then shows the Mac's value.
  private func binding<Value: Equatable>(
    _ current: Value, patch: @escaping (Value) -> [String: JSONValue]
  ) -> Binding<Value> {
    Binding(
      get: { current },
      set: { value in
        guard value != current else { return }
        error = nil
        Task {
          do {
            try await app.updateMacSettings(patch(value))
          } catch {
            self.error = "Couldn't change this on the Mac: \(error.localizedDescription)"
          }
        }
      })
  }

  private static var version: String {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? "–"
    let build = info?["CFBundleVersion"] as? String ?? "–"
    return "\(short) (\(build))"
  }
}

extension View {
  /// Asks before unpairing: once confirmed, this iPhone needs a new code from the Mac.
  func confirmsUnpair(_ isPresented: Binding<Bool>, unpair: @escaping () -> Void) -> some View {
    confirmationDialog("Unpair this iPhone?", isPresented: isPresented, titleVisibility: .visible) {
      Button("Unpair", role: .destructive, action: unpair)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("You'll need to scan a new code from your Mac to use Synara here again.")
    }
    .sensoryFeedback(.warning, trigger: isPresented.wrappedValue) { _, shown in shown }
  }
}
