import SwiftUI
import SynaraKit

/// Accounts hidden from the sidebar's usage rings, chosen in Settings.
enum UsagePrefs {
  static let hiddenKey = "hiddenUsageAccounts"

  static func hidden(_ raw: String) -> Set<String> {
    Set(raw.split(separator: ",").map(String.init))
  }

  static func toggled(_ raw: String, _ id: String, visible: Bool) -> String {
    var ids = hidden(raw)
    if visible { ids.remove(id) } else { ids.insert(id) }
    return ids.sorted().joined(separator: ",")
  }
}

/// Calm until a limit gets close, then amber, then red.
private func usageTint(_ fraction: Double) -> Color {
  switch fraction {
  case 0.9...: Theme.danger
  case 0.7..<0.9: Theme.warning
  default: Theme.foreground.opacity(0.85)
  }
}

// MARK: - Sidebar rings

/// The drawer's usage, like the desktop's sidebar rings: one ring pair per account
/// (outer 5-hour, inner weekly). Tap for the full view.
struct UsageRings: View {
  @Environment(AppModel.self) private var app
  @AppStorage(UsagePrefs.hiddenKey) private var hiddenRaw = ""
  let openFull: () -> Void

  private var snapshots: [UsageSnapshot] {
    let hidden = UsagePrefs.hidden(hiddenRaw)
    return app.readyUsage.filter { !hidden.contains($0.id) }
  }

  var body: some View {
    if !snapshots.isEmpty {
      Button(action: openFull) {
        HStack(spacing: 10) {
          ForEach(snapshots) { snapshot in
            AccountRing(snapshot: snapshot, name: app.account(snapshot.id)?.name ?? snapshot.provider)
          }
          Spacer(minLength: 0)
          SolarIcon("chevron-right", size: 14)
            .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Usage")
      .accessibilityHint("Shows usage for every account")
      .transition(.opacity)
    }
  }
}

private struct AccountRing: View {
  let snapshot: UsageSnapshot
  let name: String

  private var fiveHour: UsageLimit? { snapshot.primaryLimits.first }
  private var weekly: UsageLimit? { snapshot.primaryLimits.count > 1 ? snapshot.primaryLimits[1] : nil }

  var body: some View {
    ZStack {
      if let fiveHour { Ring(fraction: fiveHour.fraction, width: 3) }
      if let weekly { Ring(fraction: weekly.fraction, width: 3).padding(5) }
      Text(Self.initials(name))
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.foreground.opacity(0.9))
    }
    .frame(width: 40, height: 40)
    .accessibilityLabel(
      "\(name): " + snapshot.primaryLimits.map { "\($0.window) \($0.percentText)" }.joined(separator: ", "))
  }

  /// "Claude Team" → "CT", "Grok" → "G".
  static func initials(_ name: String) -> String {
    let words = name.split(separator: " ")
    return words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
  }
}

private struct Ring: View {
  let fraction: Double
  let width: CGFloat

  var body: some View {
    ZStack {
      Circle().stroke(Theme.surfaceRaised, lineWidth: width)
      Circle()
        .trim(from: 0, to: max(fraction, 0.015))
        .stroke(usageTint(fraction), style: StrokeStyle(lineWidth: width, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .animation(Theme.enter, value: fraction)
  }
}

// MARK: - Full view

/// Every account's limits with bars, plans, reset times and per-model windows.
struct UsageSheet: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var isRefreshing = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 10) {
          ForEach(app.readyUsage) { snapshot in
            UsageCard(snapshot: snapshot, name: app.account(snapshot.id)?.name ?? snapshot.provider)
          }
          if app.readyUsage.isEmpty {
            Text("No account is reporting usage yet.")
              .font(.system(size: 15))
              .foregroundStyle(Theme.muted)
              .padding(.top, 40)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
      }
      .scrollIndicators(.hidden)
      .refreshable { await app.refreshUsage(force: true) }
      .background(Theme.background)
      .navigationTitle("Usage")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            isRefreshing = true
            Task {
              await app.refreshUsage(force: true)
              isRefreshing = false
            }
          } label: {
            if isRefreshing { ProgressView().tint(Theme.muted) } else { SolarIcon("refresh", size: 20) }
          }
          .disabled(isRefreshing)
          .accessibilityLabel("Refresh usage")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }.fontWeight(.semibold)
        }
      }
    }
    .tint(Theme.foreground)
    .preferredColorScheme(.dark)
  }
}

private struct UsageCard: View {
  let snapshot: UsageSnapshot
  let name: String

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(name)
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Theme.foreground)
        if let plan = snapshot.planName {
          Text(plan).font(.system(size: 14)).foregroundStyle(Theme.faint)
        }
        Spacer(minLength: 0)
      }
      .lineLimit(1)

      ForEach(snapshot.limits) { limit in
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Text(limit.window).foregroundStyle(Theme.foreground.opacity(0.88))
            Spacer(minLength: 4)
            Text(limit.percentText)
              .foregroundStyle(limit.fraction >= 0.7 ? usageTint(limit.fraction) : Theme.foreground.opacity(0.88))
              .monospacedDigit()
              .contentTransition(.numericText(value: limit.usedPercent ?? 0))
          }
          .font(.system(size: 15, weight: .medium))

          // The fill scales from the leading edge, so new numbers glide instead of re-laying out.
          Capsule()
            .fill(Theme.surfaceRaised)
            .frame(height: 5)
            .overlay(alignment: .leading) {
              Capsule()
                .fill(usageTint(limit.fraction))
                .scaleEffect(x: max(limit.fraction, 0.02), anchor: .leading)
            }
            .clipShape(.capsule)
            .animation(Theme.enter, value: limit.fraction)

          if let reset = limit.resetText() {
            Text(reset).font(.system(size: 13)).foregroundStyle(Theme.faint)
          }
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(16)
    .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))
  }
}
