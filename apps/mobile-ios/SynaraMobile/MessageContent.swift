import HighlightSwift
import MarkdownUI
import SwiftUI
import SynaraKit
import UIKit

// How a chat's content looks: Markdown replies, code, images, attachments, file links and
// tool calls, styled after Synara's desktop timeline.

// MARK: - Markdown

/// A reply rendered as GitHub-flavored Markdown.
struct ReplyText: View {
  let text: String

  var body: some View {
    Markdown(FileLinks.linkify(text))
      .markdownTheme(ChatMarkdown.theme)
      .markdownImageProvider(ChatImageProvider())
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

enum ChatMarkdown {
  static let theme = MarkdownUI.Theme()
    .text {
      ForegroundColor(Theme.foreground)
      FontSize(17)
    }
    .code {
      FontFamilyVariant(.monospaced)
      FontSize(.em(0.84))
      BackgroundColor(Theme.surfaceRaised)
    }
    .strong { FontWeight(.semibold) }
    .link { ForegroundColor(Theme.link) }
    .heading1 { heading($0, size: 1.3) }
    .heading2 { heading($0, size: 1.18) }
    .heading3 { heading($0, size: 1.06) }
    .heading4 { heading($0, size: 1) }
    .heading5 { heading($0, size: 1) }
    .heading6 { heading($0, size: 1) }
    .paragraph { configuration in
      configuration.label
        .fixedSize(horizontal: false, vertical: true)
        .relativeLineSpacing(.em(0.24))
        .markdownMargin(top: 0, bottom: 14)
    }
    .blockquote { configuration in
      HStack(spacing: 12) {
        Capsule().fill(Theme.faint).frame(width: 3)
        configuration.label.markdownTextStyle { ForegroundColor(Theme.muted) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .markdownMargin(top: 0, bottom: 14)
    }
    .codeBlock { configuration in
      CodeBlock(code: configuration.content, language: configuration.language)
        .markdownMargin(top: 2, bottom: 16)
    }
    .listItem { configuration in
      configuration.label.markdownMargin(top: .em(0.3))
    }
    .taskListMarker { configuration in
      SolarIcon(configuration.isCompleted ? "success" : "tool", size: 16)
        .foregroundStyle(configuration.isCompleted ? Theme.success : Theme.faint)
        .relativeFrame(minWidth: .em(1.5), alignment: .leading)
    }
    .table { configuration in
      ScrollView(.horizontal, showsIndicators: false) {
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .markdownTableBorderStyle(.init(color: Theme.border))
          .markdownTableBackgroundStyle(.alternatingRows(Color.clear, Theme.surface))
      }
      .markdownMargin(top: 0, bottom: 16)
    }
    .tableCell { configuration in
      configuration.label
        .markdownTextStyle {
          FontSize(.em(0.9))
          if configuration.row == 0 { FontWeight(.semibold) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
    }
    .thematicBreak {
      Capsule().fill(Theme.border).frame(height: 1).markdownMargin(top: 18, bottom: 18)
    }

  private static func heading(_ configuration: BlockConfiguration, size: Double) -> some View {
    configuration.label
      .relativeLineSpacing(.em(0.12))
      .markdownMargin(top: 18, bottom: 8)
      .markdownTextStyle {
        FontWeight(.semibold)
        FontSize(.em(size))
      }
  }

}

// MARK: - Code

/// A fenced code block: language, copy, and highlighted text that scrolls sideways.
struct CodeBlock: View {
  let code: String
  let language: String?
  @State private var highlighted: AttributedString?
  @State private var copied = false

  private static let highlight = Highlight()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(language?.isEmpty == false ? language! : "code")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Theme.muted)
        Spacer()
        Button(action: copy) {
          HStack(spacing: 5) {
            SolarIcon(copied ? "copied" : "copy", size: 15)
            Text(copied ? "Copied" : "Copy").font(.system(size: 12.5, weight: .medium))
          }
          .foregroundStyle(copied ? Theme.foreground : Theme.muted)
          .contentTransition(.opacity)
          .frame(minHeight: 32)
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(copied ? "Copied" : "Copy code")
      }
      .padding(.leading, 14)
      .padding(.trailing, 10)
      .animation(Theme.quick, value: copied)

      ScrollView(.horizontal, showsIndicators: false) {
        Text(highlighted ?? AttributedString(code))
          .font(.system(size: 13.5, design: .monospaced))
          .lineSpacing(3)
          .foregroundStyle(Theme.foreground.opacity(0.92))
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .padding(.horizontal, 14)
          .padding(.bottom, 14)
          .padding(.top, 2)
      }
    }
    .background(Theme.codeBackground, in: .rect(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border))
    .sensoryFeedback(.success, trigger: copied) { _, now in now }
    .task(id: code) {
      // Streaming changes the code many times a second; colour it once it settles.
      try? await Task.sleep(for: .milliseconds(highlighted == nil ? 60 : 300))
      guard !Task.isCancelled, code.count < 20_000 else { return }
      let colors = HighlightColors.dark(.github)
      let result =
        if let language, !language.isEmpty {
          try? await Self.highlight.attributedText(code, language: language, colors: colors)
        } else {
          try? await Self.highlight.attributedText(code, colors: colors)
        }
      if !Task.isCancelled, let result { highlighted = result }
    }
  }

  private func copy() {
    UIPasteboard.general.string = code
    copied = true
    Task {
      try? await Task.sleep(for: .seconds(1.6))
      copied = false
    }
  }
}

// MARK: - Images

struct ChatImageProvider: ImageProvider {
  func makeImage(url: URL?) -> some View {
    ChatImage(source: .reference(url?.absoluteString ?? ""))
  }
}

/// Decoded images, so scrolling back up doesn't fetch them again.
private let imageCache = NSCache<NSString, UIImage>()

/// An image from the chat: an attachment, a file on the Mac, or a web image. Tap to view full screen.
struct ChatImage: View {
  enum Source: Hashable {
    case attachment(String)
    case reference(String)
  }

  let source: Source
  var name: String?
  var maxHeight: CGFloat = 320
  @Environment(ThreadModel.self) private var model
  @State private var image: UIImage?
  @State private var failed = false
  @State private var isExpanded = false

  private var key: NSString { "\(source)" as NSString }

  var body: some View {
    Group {
      if let image {
        Button { isExpanded = true } label: {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxHeight: maxHeight)
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .transition(.opacity)
      } else if failed {
        HStack(spacing: 8) {
          SolarIcon("image", size: 18)
          Text(name ?? "Image unavailable").lineLimit(1)
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.surface, in: .rect(cornerRadius: 12, style: .continuous))
      } else {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(Theme.surface)
          .frame(width: 220, height: 160)
          .overlay { ProgressView().tint(Theme.muted) }
      }
    }
    .animation(Theme.quick, value: image != nil)
    .task(id: source) { await load() }
    .fullScreenCover(isPresented: $isExpanded) {
      if let image { ImageViewer(image: image) }
    }
    .accessibilityLabel(name ?? "Image")
  }

  private func load() async {
    if let cached = imageCache.object(forKey: key) {
      image = cached
      return
    }
    do {
      let data =
        switch source {
        case .attachment(let id): try await model.attachmentData(id)
        case .reference(let reference): try await model.imageData(source: reference)
        }
      guard let decoded = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
      imageCache.setObject(decoded, forKey: key)
      image = decoded
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }
}

/// Full-screen image: pinch or double-tap to zoom, swipe down or tap close to dismiss.
private struct ImageViewer: View {
  let image: UIImage
  @Environment(\.dismiss) private var dismiss
  @State private var scale: CGFloat = 1
  @GestureState private var pinch: CGFloat = 1
  @State private var drag: CGSize = .zero

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.black.opacity(1 - min(abs(drag.height) / 400, 0.6)).ignoresSafeArea()
      Image(uiImage: image)
        .resizable()
        .scaledToFit()
        .scaleEffect(scale * pinch)
        .offset(drag)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gesture(
          MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in withAnimation(Theme.enter) { scale = min(max(scale * value.magnification, 1), 5) } }
        )
        .simultaneousGesture(
          DragGesture()
            .onChanged { value in if scale == 1 { drag = value.translation } }
            .onEnded { value in
              if scale == 1, abs(value.translation.height) > 120 || abs(value.velocity.height) > 800 {
                dismiss()
              } else {
                withAnimation(Theme.enter) { drag = .zero }
              }
            }
        )
        .onTapGesture(count: 2) { withAnimation(Theme.enter) { scale = scale > 1 ? 1 : 2.5 } }
        .accessibilityLabel("Image")

      Button { dismiss() } label: {
        CircleButtonLabel { SolarIcon("failed", size: 22) }
      }
      .buttonStyle(PressableStyle(scale: 0.92))
      .accessibilityLabel("Close")
      .padding(.trailing, 16)
      .padding(.top, 8)
    }
  }
}

// MARK: - Attachments

/// What the user sent with a message: images as thumbnails, files and quotes as chips.
struct AttachmentStrip: View {
  let attachments: [Attachment]

  var body: some View {
    VStack(alignment: .trailing, spacing: 8) {
      let images = attachments.filter { $0.type == "image" }
      if !images.isEmpty {
        HStack(spacing: 8) {
          ForEach(images) { ChatImage(source: .attachment($0.id), name: $0.name, maxHeight: images.count == 1 ? 260 : 140) }
        }
      }
      ForEach(attachments.filter { $0.type != "image" }) { attachment in
        if attachment.type == "file" {
          HStack(spacing: 10) {
            SolarIcon("document", size: 20).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 1) {
              Text(attachment.name ?? "File").font(.system(size: 15, weight: .medium)).lineLimit(1)
              if let size = attachment.sizeBytes {
                Text(size.formatted(.byteCount(style: .file))).font(.system(size: 12)).foregroundStyle(Theme.faint)
              }
            }
          }
          .foregroundStyle(Theme.foreground)
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .background(Theme.surface, in: .rect(cornerRadius: 14, style: .continuous))
        } else if let quote = attachment.text {
          Text(quote)
            .font(.system(size: 14))
            .foregroundStyle(Theme.muted)
            .lineLimit(3)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .overlay(alignment: .leading) { Capsule().fill(Theme.faint).frame(width: 2) }
        }
      }
    }
  }
}

// MARK: - Files

struct FileReference: Identifiable, Hashable {
  let id: String
}

/// A file the agent mentioned, opened from its project on the Mac.
struct FileSheet: View {
  let reference: String
  @Environment(ThreadModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var contents: String?
  @State private var error: String?

  private var path: String { FileLinks.path(reference) }
  private var fileExtension: String { (path as NSString).pathExtension.lowercased() }
  private var isImage: Bool { ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff"].contains(fileExtension) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        SolarIcon(isImage ? "image" : "document", size: 22).foregroundStyle(Theme.muted)
        VStack(alignment: .leading, spacing: 1) {
          Text((path as NSString).lastPathComponent)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.foreground)
          Text(path).font(.system(size: 12)).foregroundStyle(Theme.faint).truncationMode(.head)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
        Button { dismiss() } label: {
          CircleButtonLabel { SolarIcon("failed", size: 20) }
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .accessibilityLabel("Close")
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)

      ScrollView {
        Group {
          if isImage {
            ChatImage(source: .reference(path), name: (path as NSString).lastPathComponent, maxHeight: 600)
          } else if let contents, ["md", "mdx", "markdown"].contains(fileExtension) {
            ReplyText(text: contents).padding(.horizontal, 4)
          } else if let contents {
            CodeBlock(code: contents, language: fileExtension.isEmpty ? nil : fileExtension)
          } else if let error {
            Text(error).font(.system(size: 15)).foregroundStyle(Theme.muted)
          } else {
            ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 40)
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 24)
      }
    }
    .background(Theme.background)
    .presentationDragIndicator(.visible)
    .task {
      guard !isImage else { return }
      do {
        contents = try await model.readFile(reference)
      } catch {
        self.error = "Couldn't open this file. \(error.localizedDescription)"
      }
    }
  }
}

// MARK: - Tool calls

/// One tool the agent ran: what it was, how it went, and its output on tap.
struct ToolCallRow: View {
  let call: ToolCall
  @State private var isExpanded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var icon: String {
    switch call.itemType {
    case "command_execution": "terminal"
    case "file_change": "edit"
    case "web_search": "globe"
    case "mcp_tool_call": "plug"
    case "image_view", "image_generation": "image"
    default: call.toolName == "Read" ? "document" : "tool"
    }
  }

  private var hasOutput: Bool { !(call.output ?? "").isEmpty || (call.detail?.count ?? 0) > 40 || call.detail?.contains("\n") == true }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        withAnimation(Theme.enter) { isExpanded.toggle() }
      } label: {
        HStack(spacing: 10) {
          SolarIcon(icon, size: 17)
          Text(call.title)
            .font(.system(size: 15, weight: .medium))
            .layoutPriority(1)
          if let detail = call.detail {
            Text(detail.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? detail)
              .font(.system(size: 13, design: .monospaced))
              .foregroundStyle(Theme.faint)
              .truncationMode(.middle)
          }
          Spacer(minLength: 6)
          if call.status == "inProgress" {
            ProgressView().controlSize(.mini).tint(Theme.muted)
          } else if call.status == "failed" {
            SolarIcon("failed", size: 16).foregroundStyle(Theme.danger)
          }
          if hasOutput {
            SolarIcon("chevron-right", size: 14)
              .foregroundStyle(Theme.faint)
              .rotationEffect(.degrees(isExpanded ? 90 : 0))
          }
        }
        .lineLimit(1)
        .foregroundStyle(Theme.muted)
        .frame(minHeight: 30)
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      .disabled(!hasOutput)
      .accessibilityLabel([call.title, call.detail, call.status == "failed" ? "failed" : nil].compactMap(\.self).joined(separator: ", "))
      .accessibilityHint(hasOutput ? (isExpanded ? "Hides the output" : "Shows the output") : "")

      if isExpanded {
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            if let detail = call.detail {
              Text(call.itemType == "command_execution" ? "$ \(detail)" : detail)
                .foregroundStyle(Theme.foreground)
            }
            if let output = call.output, !output.isEmpty {
              Text(output).foregroundStyle(Theme.foreground.opacity(0.7))
            }
          }
          .font(.system(size: 12.5, design: .monospaced))
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
          .padding(12)
        }
        .frame(maxHeight: 240)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.codeBackground, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border))
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
      }
    }
  }
}
