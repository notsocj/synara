import SwiftUI
import SynaraKit

struct ThreadView: View {
  @State var model: ThreadModel
  let title: String

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(model.state.messages.filter { $0.role != "system" && !$0.text.isEmpty }) { message in
            MessageBubble(message: message).id(message.id)
          }
          if model.state.isRunning {
            HStack(spacing: 8) {
              ProgressView()
              Text("Working…").foregroundStyle(.secondary)
            }
            .id("working")
          }
        }
        .padding()
      }
      .defaultScrollAnchor(.bottom)
      .onChange(of: model.state.messages.last?.text) {
        if let last = model.state.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
      }
      .overlay {
        if !model.state.isLoaded { ProgressView() }
      }
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 8) {
        ForEach(model.state.pendingApprovals) { approval in
          ApprovalCard(approval: approval) { decision in
            Task { await model.respond(to: approval, decision) }
          }
        }
        if let error = model.error {
          Text(error).font(.footnote).foregroundStyle(.red)
        }
        Composer(model: model)
      }
      .padding(.horizontal)
      .padding(.vertical, 8)
      .background(.bar)
    }
    .navigationTitle(model.state.title.isEmpty ? title : model.state.title)
    .navigationBarTitleDisplayMode(.inline)
    .task { await model.follow() }
  }
}

struct MessageBubble: View {
  let message: Message

  private var isUser: Bool { message.role == "user" }

  var body: some View {
    HStack {
      if isUser { Spacer(minLength: 40) }
      Text(rendered)
        .textSelection(.enabled)
        .padding(isUser ? 12 : 0)
        .background(isUser ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 16))
      if !isUser { Spacer(minLength: 0) }
    }
  }

  private var rendered: AttributedString {
    (try? AttributedString(
      markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(message.text)
  }
}

struct ApprovalCard: View {
  let approval: Activity
  let respond: (Command.Decision) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(approval.summary, systemImage: "hand.raised.fill")
        .font(.headline)
        .foregroundStyle(.orange)
      if let detail = approval.detail {
        Text(detail)
          .font(.system(.footnote, design: .monospaced))
          .lineLimit(6)
          .textSelection(.enabled)
      }
      HStack {
        Button("Allow") { respond(.accept) }
          .buttonStyle(.borderedProminent)
        Button("Allow for Session") { respond(.acceptForSession) }
          .buttonStyle(.bordered)
        Spacer()
        Button("Deny", role: .destructive) { respond(.decline) }
          .buttonStyle(.bordered)
      }
    }
    .padding()
    .background(.orange.opacity(0.1), in: .rect(cornerRadius: 12))
  }
}

struct Composer: View {
  @Bindable var model: ThreadModel

  var body: some View {
    HStack(alignment: .bottom, spacing: 8) {
      TextField("Message", text: $model.draft, axis: .vertical)
        .lineLimit(1...6)
        .textFieldStyle(.roundedBorder)
      if model.state.isRunning {
        Button {
          Task { await model.stop() }
        } label: {
          Image(systemName: "stop.circle.fill").font(.title)
        }
        .accessibilityLabel("Stop")
        .tint(.red)
      }
      Button {
        Task { await model.send() }
      } label: {
        Image(systemName: "arrow.up.circle.fill").font(.title)
      }
      .accessibilityLabel("Send")
      .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSending)
    }
  }
}
