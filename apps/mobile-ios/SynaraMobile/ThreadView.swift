import SwiftUI
import SynaraKit

struct ThreadView: View {
  @State var model: ThreadModel
  @State private var openedFile: FileReference?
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

  var body: some View {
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
        let target: String? = showsWorking ? "working" : items.last?.id
        if let target { withAnimation(Theme.enter) { proxy.scrollTo(target, anchor: .bottom) } }
      }
      // Streaming updates arrive many times a second: follow them without animating.
      .onChange(of: tail) {
        if let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
      }
      .overlay {
        if !model.state.isLoaded { ProgressView().tint(Theme.muted) }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 10) {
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
      .foregroundStyle(primary ? Color.black : Theme.foreground)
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
          .background(.black.opacity(0.35), in: .rect(cornerRadius: 10, style: .continuous))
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
        .foregroundStyle(primary ? Color.black : Theme.foreground)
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

  private var hasText: Bool { !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private var canSend: Bool { hasText || !model.photos.isEmpty }
  private var showsStop: Bool { model.state.isRunning && !canSend }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !model.photos.isEmpty {
        PhotoStrip(model: model)
          .transition(.opacity)
      }
      TextField("", text: $model.draft, prompt: Text("Ask Synara").foregroundStyle(Theme.muted), axis: .vertical)
        .lineLimit(1...6)
        .font(.system(size: 17))
        .foregroundStyle(Theme.foreground)
        .tint(Theme.foreground)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)

      HStack(spacing: 8) {
        PhotoButton(model: model)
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
            colors: [.white.opacity(0.16), .white.opacity(0.05), .white.opacity(0.03)],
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
        ProgressView().tint(.black)
      } else {
        SolarIcon(icon, size: size)
      }
    }
      .foregroundStyle(active ? Color.black : Theme.faint)
      .frame(width: 36, height: 36)
      .background(active ? Theme.foreground : Theme.surface, in: .circle)
  }
}
