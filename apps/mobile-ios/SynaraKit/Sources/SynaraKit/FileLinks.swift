import Foundation

/// File references in replies, opened like Synara's file chips.
public enum FileLinks {
  private static let fileSpan = try! NSRegularExpression(
    pattern: #"(?<![\[`])`((?:[\w@~.+-]+/)*[\w@~.+-]+\.([A-Za-z0-9]{1,8})(?:#L\d+|(?::\d+){0,2}))`(?![\]`])"#)
  private static let codeExtensions: Set<String> = [
    "ts", "tsx", "js", "jsx", "mjs", "cjs", "json", "md", "mdx", "swift", "py", "rb", "go", "rs", "java", "kt",
    "c", "h", "cc", "cpp", "m", "mm", "css", "scss", "html", "vue", "svelte", "yml", "yaml", "toml", "sh", "zsh",
    "txt", "plist", "xml", "sql", "png", "jpg", "jpeg", "gif", "webp", "svg", "pdf", "env", "lock",
  ]

  /// Local links whose path has spaces, which CommonMark won't parse: `[a](/x/My Docs/a.md)`.
  private static let spacedLink = try! NSRegularExpression(pattern: #"\]\(((?:/|~/|\./)[^)"\n]*\s[^)"\n]*)\)"#)

  /// Turns inline code that names a file (`src/app.ts:12`) into a link, so it opens like Synara's file chips,
  /// and encodes spaces in local link paths so they stay links. Fenced code is left alone.
  public static func linkify(_ text: String) -> String {
    guard text.contains("`") || text.contains("](") else { return text }
    var inFence = false
    return text.split(separator: "\n", omittingEmptySubsequences: false).map { substring in
      let line = String(substring)
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        inFence.toggle()
        return line
      }
      if inFence { return line }
      var result = line
      for match in spacedLink.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
        guard let pathRange = Range(match.range(at: 1), in: result) else { continue }
        result.replaceSubrange(pathRange, with: result[pathRange].replacingOccurrences(of: " ", with: "%20"))
      }
      let range = NSRange(result.startIndex..., in: result)
      for match in fileSpan.matches(in: result, range: range).reversed() {
        guard let whole = Range(match.range, in: result), let pathRange = Range(match.range(at: 1), in: result),
          let extRange = Range(match.range(at: 2), in: result)
        else { continue }
        let path = String(result[pathRange])
        guard path.contains("/") || codeExtensions.contains(result[extRange].lowercased()) else { continue }
        let target = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(["#", ":"])) ?? path
        result.replaceSubrange(whole, with: "[`\(path)`](\(target))")
      }
      return result
    }.joined(separator: "\n")
  }

  /// `file:///a/b.ts`, `a/b.ts:12` or `a/b.ts#L12` → `a/b.ts`.
  public static func path(_ reference: String) -> String {
    var path = reference.hasPrefix("file://") ? (URL(string: reference)?.path ?? reference) : reference
    path = path.removingPercentEncoding ?? path
    if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
    if let range = path.range(of: #"(:\d+){1,2}$"#, options: .regularExpression) { path.removeSubrange(range) }
    return path
  }
}
