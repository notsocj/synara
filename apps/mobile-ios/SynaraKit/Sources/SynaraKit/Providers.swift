import Foundation

/// The model a chat runs on: which account (provider instance), which model, and its options
/// such as reasoning effort. Sent with each message, like the desktop composer does.
public struct ModelSelection: Codable, Hashable, Sendable {
  public var provider: String
  public var instanceId: String?
  public var model: String
  public var options: [String: JSONValue]?
  public var supportsAutoMode: Bool?

  public init(
    provider: String, instanceId: String?, model: String, options: [String: JSONValue]? = nil,
    supportsAutoMode: Bool? = nil
  ) {
    self.provider = provider
    self.instanceId = instanceId
    self.model = model
    self.options = options
    self.supportsAutoMode = supportsAutoMode
  }

  /// The account this selection runs on; old threads only stored the provider.
  public var accountId: String { instanceId ?? provider }
}

/// One signed-in account on the Mac (`server.getConfig` providers).
public struct ProviderAccount: Decodable, Identifiable, Hashable, Sendable {
  public let provider: String
  public let instanceId: String
  public let displayName: String?
  public let enabled: Bool?
  public let available: Bool?
  public let authLabel: String?

  public var id: String { instanceId }
  public var name: String { displayName ?? provider }
}

/// A model an account offers (`provider.listModels`).
public struct ModelOption: Decodable, Identifiable, Hashable, Sendable {
  public let slug: String
  public let name: String?
  public let resolvedModel: String?
  public let optionDescriptors: [OptionDescriptor]?
  /// Claude models say whether they can run in Auto ("Approve for me").
  public let supportsAutoMode: Bool?

  public var id: String { slug }
  public var title: String { name ?? slug }

  /// Threads store either the slug ("opus") or the resolved id ("claude-opus-5-5").
  public func matches(_ model: String) -> Bool { slug == model || resolvedModel == model }

  /// The one option a stored model means. Several slugs can resolve to the same id
  /// ("default" and "opus"), so an exact slug wins over a resolved match.
  public static func find(_ model: String, in options: [ModelOption]) -> ModelOption? {
    options.first { $0.slug == model } ?? options.first { $0.resolvedModel == model }
  }

  /// The reasoning-effort choice, when the model has one ("effort" on Claude, "reasoningEffort" elsewhere).
  public var effort: OptionDescriptor? {
    optionDescriptors?.first { $0.type == "select" && ($0.id == "effort" || $0.id == "reasoningEffort") }
  }
}

public struct OptionDescriptor: Decodable, Hashable, Sendable {
  public let id: String
  public let label: String?
  public let type: String
  public let options: [Choice]?

  public struct Choice: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String?
    public let isDefault: Bool?
    public var title: String { label ?? id }
  }

  public var defaultChoice: Choice? { options?.first { $0.isDefault == true } }
}

/// Live usage for one account (`server.listProviderUsage`).
public struct UsageSnapshot: Decodable, Identifiable, Hashable, Sendable {
  public let provider: String
  public let instanceId: String?
  public let status: String
  public let planName: String?
  public let detail: String?
  public let limits: [UsageLimit]

  public var id: String { instanceId ?? provider }
  public var isReady: Bool { status == "ok" && !limits.isEmpty }

  /// The 5-hour and weekly windows lead; per-model windows follow.
  public var primaryLimits: [UsageLimit] {
    let order = ["5h", "Weekly"]
    let main = order.compactMap { window in limits.first { $0.window == window } }
    return main.isEmpty ? Array(limits.prefix(2)) : main
  }
}

public struct UsageLimit: Decodable, Hashable, Sendable, Identifiable {
  public let window: String
  public let usedPercent: Double?
  public let resetsAt: String?

  public var id: String { window }
  /// 0...1, for bars and rings.
  public var fraction: Double { min(max((usedPercent ?? 0) / 100, 0), 1) }
  public var percentText: String { "\(Int((usedPercent ?? 0).rounded()))%" }
  public var shortWindow: String { window == "Weekly" ? "Week" : window }

  /// "Resets in 2h 5m", "Resets in 3d", or nil when unknown or past.
  public func resetText(now: Date = .now) -> String? {
    guard let resetsAt, let date = Self.parse(resetsAt) else { return nil }
    let seconds = Int(date.timeIntervalSince(now))
    guard seconds > 0 else { return nil }
    let minutes = seconds / 60
    let hours = minutes / 60
    let days = hours / 24
    if days >= 1 { return "Resets in \(days)d \(hours % 24)h" }
    if hours >= 1 { return "Resets in \(hours)h \(minutes % 60)m" }
    return "Resets in \(max(minutes, 1))m"
  }

  static func parse(_ text: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
      ?? (try? Date.ISO8601FormatStyle().parse(text))
  }
}
