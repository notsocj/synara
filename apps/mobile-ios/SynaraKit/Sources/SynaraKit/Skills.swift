import Foundation

/// A skill the chat's agent can load, as `provider.listSkills` reports it.
public struct Skill: Decodable, Identifiable, Hashable, Sendable {
  public let name: String
  public let description: String?
  public let path: String
  public let enabled: Bool
  public let interface: Interface?

  public struct Interface: Decodable, Hashable, Sendable {
    public let displayName: String?
    public let shortDescription: String?
  }

  public var id: String { path }
  public var title: String { interface?.displayName ?? name }
  public var summary: String? { interface?.shortDescription ?? description }

  public init(name: String, path: String, description: String? = nil, enabled: Bool = true) {
    self.name = name
    self.path = path
    self.description = description
    self.enabled = enabled
    interface = nil
  }
}

/// How a message names a skill, matching the desktop composer: `/name` (Pi: `/skill:name`), or `$name`.
public enum SkillMention {
  public static func prefix(provider: String) -> String { provider == "pi" ? "/skill:" : "/" }

  /// The skills the text names as a whole word, which are the ones the message sends.
  public static func mentioned(in text: String, from skills: [Skill], provider: String) -> [Skill] {
    let prefixes = provider == "pi" ? [prefix(provider: provider)] : [prefix(provider: provider), "$"]
    let words = Set(text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() })
    return skills.filter { skill in prefixes.contains { words.contains(($0 + skill.name).lowercased()) } }
  }

  /// The `/query` being typed at the end of the text, if any, without its prefix.
  public static func query(in text: String, provider: String) -> String? {
    let last = text[lastWordStart(text)...]
    let prefix = prefix(provider: provider)
    guard last.hasPrefix(prefix) else { return nil }
    return String(last.dropFirst(prefix.count))
  }

  /// Replaces the `/query` being typed (or appends) with the full mention and a space after it.
  public static func complete(_ text: String, with skill: Skill, provider: String) -> String {
    let mention = prefix(provider: provider) + skill.name + " "
    if query(in: text, provider: provider) != nil { return String(text[..<lastWordStart(text)]) + mention }
    let needsSpace = text.last.map { !$0.isWhitespace } ?? false
    return text + (needsSpace ? " " : "") + mention
  }

  private static func lastWordStart(_ text: String) -> String.Index {
    text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
  }
}
