import SwiftUI
import SynaraKit

struct ThreadView: View {
  @State var model: ThreadModel
  /// Opens another chat, for capsules that point at one.
  var openThread: (String) -> Void = { _ in }
  @State private var openedFile: FileReference?
  /// Pinned to the newest message; scrolling up by hand lets go, reaching the bottom takes hold.
  @State private var isFollowing = true
  @State private var isUserScrolling = false
  /// Set by the jump button until the bottom is reached, so the fling it interrupted can't
  /// count as scrolling away.
  @State private var isJumping = false
  @State private var visibleIds: Set<String> = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var rows: [TimelineRow] { model.state.timeline }

  /// Runs of tool calls collapse into one tight group, like the desktop's work log.
  private var items: [ChatItem] {
    var items: [ChatItem] = []
    for row in rows {
      switch row.kind {
      case .message(let message, let text): items.append(.message(id: row.id, message, text))
      case .tool(let call):
        if case .tools(let id, let calls) = items.last {
          items[items.count - 1] = .tools(id: id, calls + [call])
        } else {
          items.append(.tools(id: row.id, [call]))
        }
      }
    }
    return items
  }

  /// The dot only shows until something visibly happens: streaming text or a running tool.
  private var showsWorking: Bool {
    guard model.state.isRunning else { return false }
    switch rows.last?.kind {
    case .message(let message, _): return !(message.role == "assistant" && message.streaming)
    case .tool(let call): return call.status != "inProgress"
    case nil: return true
    }
  }

  /// Changes whenever the bottom of the chat grows, so the view can follow it.
  private var tail: String {
    switch rows.last?.kind {
    case .message(_, let text): "\(rows.count)-\(text.count)"
    case .tool(let call): "\(rows.count)-\(call.status)"
    case nil: ""
    }
  }

  private var rowTransition: AnyTransition {
    .asymmetric(
      insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)),
      removal: .opacity)
  }

  private enum BottomDistance { case atBottom, near, far }

  var body: some View {
    let items = self.items
    let checkpoints = Checkpoint.make(from: items)
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 18) {
          ForEach(items) { item in
            Group {
              switch item {
              case .message(_, let message, let text): MessageRow(message: message, text: text)
              case .tools(_, let calls): ToolGroup(calls: calls)
              }
            }
            .id(item.id)
            .transition(rowTransition)
          }
          if showsWorking {
            WorkingRow()
              .id("working")
              .transition(.opacity)
          }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 20)
        // Animate new rows only after the first load, so opening a long chat doesn't cascade.
        .animation(model.state.isLoaded ? Theme.enter : nil, value: rows.count)
        .animation(Theme.quick, value: showsWorking)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .defaultScrollAnchor(.bottom)
      .onChange(of: rows.count) {
        // Your own message always brings you back down.
        if case .message(let message, _) = rows.last?.kind, message.role == "user" { isFollowing = true }
        guard isFollowing else { return }
        let target: String? = showsWorking ? "working" : items.last?.id
        if let target { withAnimation(Theme.enter) { proxy.scrollTo(target, anchor: .bottom) } }
      }
      // Streaming updates arrive many times a second: follow them without animating.
      .onChange(of: tail) {
        if isFollowing, let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
      }
      .onScrollPhaseChange { _, phase in
        isUserScrolling = phase == .interacting || phase == .decelerating
        if phase == .interacting { isJumping = false }
      }
      .onScrollGeometryChange(for: BottomDistance.self) { geometry in
        let distance = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
        return distance < 40 ? .atBottom : distance < 200 ? .near : .far
      } action: { _, distance in
        if distance == .atBottom {
          isFollowing = true
          isJumping = false
        } else if distance == .far, isUserScrolling, !isJumping {
          isFollowing = false
        }
      }
      .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { visibleIds = Set($0) }
      .overlay {
        if !model.state.isLoaded { ProgressView().tint(Theme.muted) }
      }
      .overlay(alignment: .bottom) {
        if !isFollowing {
          JumpToLatestButton {
            isFollowing = true
            isJumping = true
            guard let target = showsWorking ? "working" : items.last?.id else { return }
            if isUserScrolling {
              // Mid-fling, an animated scroll loses to the momentum; a direct jump stops it.
              proxy.scrollTo(target, anchor: .bottom)
            } else {
              withAnimation(Theme.enter) { proxy.scrollTo(target, anchor: .bottom) }
            }
          }
          .padding(.bottom, 12)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)).combined(with: .offset(y: 8)))
        }
      }
      .animation(Theme.quick, value: isFollowing)
      .overlay(alignment: .trailing) {
        if checkpoints.count > 1 {
          GeometryReader { geometry in
            let (anchor, visible) = readingPosition(checkpoints, items: items)
            CheckpointRail(
              checkpoints: checkpoints, anchorId: anchor, visibleIds: visible,
              maxHeight: min(geometry.size.height * 0.5, 380)
            ) { checkpoint in
              isFollowing = false
              proxy.scrollTo(checkpoint.id, anchor: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          }
          .frame(width: 44)
          .transition(.opacity)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 10) {
        ComposerCapsules(model: model, openThread: openThread)
        if let review = model.state.cacheReview {
          CacheReviewCard(review: review) { decision in
            Task { await model.respond(to: review, decision) }
          }
          .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
        ForEach(model.state.pendingApprovals) { approval in
          ApprovalCard(approval: approval) { decision in
            Task { await model.respond(to: approval, decision) }
          }
          .transition(
            reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
        if let error = model.error {
          Text(error)
            .font(.system(size: 13))
            .foregroundStyle(Theme.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .transition(.opacity)
        }
        Composer(model: model)
      }
      .padding(.horizontal, 12)
      .padding(.top, 8)
      .padding(.bottom, 6)
      .background {
        // Messages fade out under the composer instead of being cut off by an edge.
        LinearGradient(
          stops: [.init(color: Theme.background.opacity(0), location: 0), .init(color: Theme.background, location: 0.35)],
          startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
      }
      .animation(Theme.enter, value: model.state.pendingApprovals.map(\.id))
      .animation(Theme.enter, value: model.state.cacheReview?.reviewId)
      .animation(Theme.quick, value: model.error)
    }
    .environment(model)
    // Web links open in Safari; anything else is a file on the Mac, shown in a sheet.
    .environment(
      \.openURL,
      OpenURLAction { url in
        if ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") { return .systemAction }
        openedFile = FileReference(id: url.absoluteString.removingPercentEncoding ?? url.absoluteString)
        return .handled
      }
    )
    .sheet(item: $openedFile) { file in
      FileSheet(reference: file.id).environment(model)
    }
    .task { await model.follow() }
    .sensoryFeedback(trigger: model.state.pendingApprovals.count) { old, new in
      new > old ? .warning : nil
    }
  }
}

extension ThreadView {
  /// The message the reader is in (the last one sent at or above the top of the screen), and
  /// every message whose turn shows on screen.
  fileprivate func readingPosition(_ checkpoints: [Checkpoint], items: [ChatItem]) -> (String?, Set<String>) {
    let index = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    let shown = visibleIds.compactMap { index[$0] }
    guard let first = shown.min(), let last = shown.max() else { return (checkpoints.last?.id, []) }
    let anchor = checkpoints.last { $0.index <= first }?.id ?? checkpoints.first?.id
    var visible: Set<String> = []
    for (position, checkpoint) in checkpoints.enumerated() {
      let end = position + 1 < checkpoints.count ? checkpoints[position + 1].index - 1 : items.count - 1
      if checkpoint.index <= last, end >= first { visible.insert(checkpoint.id) }
    }
    return (anchor, visible)
  }
}

/// Shows once you scroll up through the chat; takes you back to the newest message.
private struct JumpToLatestButton: View {
  let action: () -> Void
  @State private var taps = 0

  var body: some View {
    Button {
      taps += 1
      action()
    } label: {
      Image(systemName: "arrow.down")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(Theme.foreground)
        .frame(width: 40, height: 40)
        .background(Theme.card, in: .circle)
        .overlay(Circle().strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .contentShape(.circle)
    }
    .buttonStyle(PressableStyle(scale: 0.9))
    .accessibilityLabel("Jump to latest message")
    .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: taps)
  }
}

// MARK: - Messages

enum ChatItem: Identifiable {
  case message(id: String, Message, String)
  case tools(id: String, [ToolCall])

  var id: String {
    switch self {
    case .message(let id, _, _), .tools(let id, _): id
    }
  }
}

/// Consecutive tool calls, packed tight. Long runs show the latest few until expanded.
private struct ToolGroup: View {
  let calls: [ToolCall]
  @State private var showsAll = false
  private let visibleCount = 3

  private var hidden: Int { showsAll ? 0 : max(calls.count - visibleCount, 0) }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if calls.count > visibleCount {
        Button {
          withAnimation(Theme.enter) { showsAll.toggle() }
        } label: {
          HStack(spacing: 8) {
            SolarIcon("chevron-down", size: 14).rotationEffect(.degrees(showsAll ? 180 : 0))
            Text(showsAll ? "Show fewer steps" : hidden == 1 ? "1 earlier step" : "\(hidden) earlier steps")
              .font(.system(size: 14, weight: .medium))
              .contentTransition(.numericText())
          }
          .foregroundStyle(Theme.faint)
          .frame(minHeight: 30)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
      }
      ForEach(calls.suffix(calls.count - hidden)) { call in
        ToolCallRow(call: call).transition(.opacity)
      }
    }
  }
}

struct MessageRow: View {
  let message: Message
  /// The whole text, or one segment of a reply that ran tools.
  let text: String

  var body: some View {
    if message.role == "user" {
      VStack(alignment: .trailing, spacing: 8) {
        if let attachments = message.attachments, !attachments.isEmpty {
          AttachmentStrip(attachments: attachments)
        }
        if !text.isEmpty {
          Text(text)
            .font(.system(size: 17))
            .foregroundStyle(Theme.foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.surfaceRaised, in: .rect(cornerRadius: 20, style: .continuous))
            .textSelection(.enabled)
        }
      }
      .padding(.leading, 56)
      .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      ReplyText(text: text)
    }
  }
}

private struct WorkingRow: View {
  var body: some View {
    HStack(spacing: 10) {
      PulseDot(size: 11)
      Text("Working")
        .font(.system(size: 15))
        .foregroundStyle(Theme.muted)
    }
    .padding(.leading, 2)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Working")
  }
}

// MARK: - Cache review

/// Synara held the message because resending a long Claude chat would re-read all of it.
/// Same choices and wording as the desktop.
struct CacheReviewCard: View {
  let review: CacheReview
  let respond: (Command.CacheDecision) -> Void
  @State private var answered: Command.CacheDecision?

  private var isBusy: Bool { !review.isActionable }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(review.title)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(Theme.foreground)
        Text(
          isBusy
            ? (review.status == "compacting" ? "Summarizing this session…" : "Sending your choice…")
            : "Resuming the full session will consume a substantial portion of your usage limits. We recommend resuming from a summary. Your message is saved until you choose."
        )
        .font(.system(size: 14))
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
        if let error = review.error, review.status == "failed" {
          Text(error).font(.system(size: 13)).foregroundStyle(Theme.danger)
        }
      }
      if !isBusy {
        VStack(spacing: 6) {
          option("Resume from summary", "Summarize this session, then send your message", .compact, primary: true)
          option("Resume full session as-is", "Send your message with the full history", .continue)
          option("Cancel this send", "Keep your message without sending it", .cancel)
        }
      } else {
        ProgressView().controlSize(.small).tint(Theme.muted)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border))
    .animation(Theme.quick, value: review.status)
    .sensoryFeedback(.impact(weight: .medium), trigger: answered)
  }

  private func option(_ title: String, _ detail: String, _ decision: Command.CacheDecision, primary: Bool = false)
    -> some View
  {
    Button {
      answered = decision
      respond(decision)
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(primary ? "\(title) (recommended)" : title).font(.system(size: 15, weight: .semibold))
        Text(detail).font(.system(size: 13)).opacity(0.7)
      }
      .foregroundStyle(primary ? Theme.onForeground : Theme.foreground)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(primary ? AnyShapeStyle(Theme.foreground) : AnyShapeStyle(Theme.surface), in: .rect(cornerRadius: 14, style: .continuous))
      .opacity(answered == nil || answered == decision ? 1 : 0.4)
    }
    .buttonStyle(PressableStyle())
    .disabled(answered != nil)
  }
}

// MARK: - Approval

struct ApprovalCard: View {
  let approval: Activity
  let respond: (Command.Decision) -> Void
  @State private var answered: Command.Decision?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        SolarIcon("shield", size: 20).foregroundStyle(Theme.warning)
        Text(approval.summary)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(Theme.foreground)
      }
      if let detail = approval.detail {
        Text(detail)
          .font(.system(size: 13, design: .monospaced))
          .foregroundStyle(Theme.foreground.opacity(0.85))
          .lineLimit(6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(Theme.codeBackground, in: .rect(cornerRadius: 10, style: .continuous))
          .textSelection(.enabled)
      }
      HStack(spacing: 8) {
        choice("Deny", .decline, primary: false)
        choice("Allow for session", .acceptForSession, primary: false)
        Spacer(minLength: 0)
        choice("Allow", .accept, primary: true)
      }
    }
    .padding(14)
    .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.warning.opacity(0.25)))
    .sensoryFeedback(.impact(weight: .medium), trigger: answered)
  }

  private func choice(_ title: String, _ decision: Command.Decision, primary: Bool) -> some View {
    Button {
      answered = decision
      respond(decision)
    } label: {
      Text(title)
        .font(.system(size: 15, weight: primary ? .semibold : .medium))
        .foregroundStyle(primary ? Theme.onForeground : Theme.foreground)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(primary ? AnyShapeStyle(Theme.foreground) : AnyShapeStyle(Theme.surface), in: .capsule)
        .opacity(answered == nil || answered == decision ? 1 : 0.4)
    }
    .buttonStyle(PressableStyle(scale: 0.95))
    .disabled(answered != nil)
  }
}

// MARK: - Composer

struct Composer: View {
  @Bindable var model: ThreadModel
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var isFocused: Bool

  private var hasText: Bool { !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private var canSend: Bool { hasText || !model.photos.isEmpty }
  private var showsStop: Bool { model.state.isRunning && !canSend }

  var body: some View {
    VStack(spacing: 8) {
      if !model.skillSuggestions.isEmpty {
        SkillSuggestions(model: model)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
      }
      card
    }
    .animation(Theme.quick, value: model.skillSuggestions.isEmpty)
    // Skills load the first time the user starts naming one.
    .task(id: model.skillQuery != nil) {
      if model.skillQuery != nil { await model.loadSkills() }
    }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !model.photos.isEmpty {
        PhotoStrip(model: model)
          .transition(.opacity)
      }
      TextField("", text: $model.draft, prompt: Text("Ask Synara").foregroundStyle(Theme.muted), axis: .vertical)
        .lineLimit(1...6)
        .focused($isFocused)
        .font(.system(size: 17))
        .foregroundStyle(Theme.foreground)
        .tint(Theme.foreground)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)

      HStack(spacing: 8) {
        PhotoButton(model: model)
        PasteImageButton(model: model)
        Button {
          model.startSkillMention()
          isFocused = true
        } label: {
          Text("/")
            .font(.system(size: 18, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.foreground.opacity(0.92))
            .frame(width: 36, height: 36)
            .background(Theme.surfaceRaised, in: .circle)
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel("Use a skill")
        ModelChip(model: model)
        Spacer(minLength: 0)
        ZStack {
          if showsStop {
            Button { Task { await model.stop() } } label: {
              ActionCircle(icon: "stop", size: 16, active: true)
            }
            .accessibilityLabel("Stop")
            .transition(.scale(scale: 0.8).combined(with: .opacity))
          } else {
            Button { Task { await model.send() } } label: {
              ActionCircle(icon: "send", size: 20, active: canSend, isBusy: model.isSending)
            }
            .disabled(!canSend || model.isSending)
            .accessibilityLabel("Send")
            .transition(.scale(scale: 0.8).combined(with: .opacity))
          }
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .animation(Theme.quick, value: showsStop)
        .animation(Theme.quick, value: canSend)
      }
      .padding(.leading, 10)
      .padding(.trailing, 8)
      .padding(.bottom, 8)
    }
    .animation(Theme.quick, value: model.photos.isEmpty)
    .background(Theme.card, in: .rect(cornerRadius: 30, style: .continuous))
    // Lit from above: a brighter rim on top that fades out down the sides.
    .overlay(
      RoundedRectangle(cornerRadius: 30, style: .continuous)
        .strokeBorder(
          LinearGradient(
            colors: [Theme.rim.opacity(0.16), Theme.rim.opacity(0.05), Theme.rim.opacity(0.03)],
            startPoint: .top, endPoint: .bottom),
          lineWidth: 1))
    .sensoryFeedback(trigger: model.isSending) { _, sending in sending ? .impact(weight: .light) : nil }
    // Names for the chip; the account is fixed per chat, so this loads once.
    .task(id: model.modelSelection?.accountId) { await model.loadModels(using: app) }
  }
}

private struct ActionCircle: View {
  let icon: String
  let size: CGFloat
  let active: Bool
  var isBusy = false

  var body: some View {
    ZStack {
      if isBusy {
        ProgressView().tint(Theme.onForeground)
      } else {
        SolarIcon(icon, size: size)
      }
    }
      .foregroundStyle(active ? Theme.onForeground : Theme.faint)
      .frame(width: 36, height: 36)
      .background(active ? Theme.foreground : Theme.surface, in: .circle)
  }
}

/// Skills matching the "/" being typed; a tap writes the full name into the message.
private struct SkillSuggestions: View {
  @Bindable var model: ThreadModel

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(model.skillSuggestions) { skill in
          Button {
            model.insert(skill)
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text("/" + skill.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.foreground)
              if let summary = skill.summary {
                Text(summary)
                  .font(.system(size: 13))
                  .foregroundStyle(Theme.muted)
                  .lineLimit(1)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .contentShape(.rect)
          }
          .buttonStyle(PressableStyle(scale: 0.98))
          .accessibilityHint(skill.summary ?? "")
        }
      }
      .padding(.vertical, 6)
    }
    .scrollIndicators(.hidden)
    .frame(maxHeight: 240)
    .fixedSize(horizontal: false, vertical: true)
    .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.border))
  }
}
