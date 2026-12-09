import SwiftUI
import SynaraKit

/// The strip of capsules above the message field, like the desktop's: each one shows only while
/// it has something to say, and the strip scrolls sideways when they don't all fit.
struct ComposerCapsules: View {
  let model: ThreadModel
  let openThread: (String) -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The account switch the note was closed for; a different switch brings it back.
  @State private var dismissedSwitch: String?

  private var createdThreads: [ThreadSummary] { app.shell.activeThreads(createdBy: model.threadId) }

  private var switchNote: (key: String, text: String)? {
    guard model.switchesAccount, let picked = model.pickedModel, let current = model.state.modelSelection,
      dismissedSwitch != picked.accountId
    else { return nil }
    // The desktop's note, cut to fit a phone's width.
    let text = picked.provider == current.provider
      ? "Uses the new account's allowance"
      : "Uses the new provider's allowance"
    return (picked.accountId, text)
  }

  var body: some View {
    let threads = createdThreads
    let note = switchNote
    if !threads.isEmpty || note != nil {
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          if !threads.isEmpty {
            CreatedThreadsCapsule(threads: threads, openThread: openThread)
              .transition(entrance)
          }
          if let note {
            NoteCapsule(icon: "arrow.triangle.2.circlepath", text: note.text) {
              dismissedSwitch = note.key
            }
            .transition(entrance)
          }
        }
        .padding(.horizontal, 4)
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled()
      .animation(Theme.enter, value: threads.map(\.id))
      .animation(Theme.enter, value: note?.key)
      .transition(.opacity)
    }
  }

  private var entrance: AnyTransition {
    reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)).combined(with: .offset(y: 6))
  }
}

/// The desktop's capsule look: a hairline-bordered pill on the card surface.
private struct CapsuleChrome: ViewModifier {
  func body(content: Content) -> some View {
    content
      .font(.system(size: 14))
      .foregroundStyle(Theme.foreground.opacity(0.92))
      .lineLimit(1)
      .frame(height: 34)
      .background(Theme.card, in: .capsule)
      .overlay(Capsule().strokeBorder(Theme.border))
  }
}

/// "2 threads": the chats this one created that are still at work, their logos stacked with
/// what each is doing. Tapping lists them; picking one opens it.
private struct CreatedThreadsCapsule: View {
  let threads: [ThreadSummary]
  let openThread: (String) -> Void

  var body: some View {
    Menu {
      ForEach(threads) { thread in
        Button { openThread(thread.id) } label: {
          Text(thread.title)
          Text(thread.workStatus == .needsYou ? "Needs you" : thread.latestReplyPreview ?? "Working")
        }
      }
    } label: {
      HStack(spacing: 8) {
        HStack(spacing: -6) {
          ForEach(threads.prefix(3)) { thread in
            ThreadLogo(provider: thread.modelSelection?.provider ?? "", status: thread.workStatus)
          }
        }
        Text(threads.count == 1 ? "1 thread" : "\(threads.count) threads")
          .contentTransition(.numericText())
      }
      .padding(.leading, 10)
      .padding(.trailing, 14)
      .modifier(CapsuleChrome())
    }
    .buttonStyle(PressableStyle(scale: 0.96))
    .accessibilityLabel(
      "\(threads.count) \(threads.count == 1 ? "thread" : "threads") this chat started, \(threads.filter { $0.workStatus == .needsYou }.count) need you")
  }
}

/// A provider logo with a small mark for what the thread is doing: a turning arc while it works,
/// an amber dot when it waits on you.
private struct ThreadLogo: View {
  let provider: String
  let status: ThreadSummary.WorkStatus?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ProviderMark(provider: provider, size: 18)
      .padding(2)
      .background(Theme.card, in: .circle)
      .overlay(alignment: .bottomTrailing) {
        Group {
          switch status {
          case .needsYou:
            Circle().fill(Theme.warning).frame(width: 7, height: 7)
          case .running:
            if reduceMotion {
              Circle().fill(Theme.foreground).frame(width: 7, height: 7)
            } else {
              Spinner()
            }
          case nil:
            EmptyView()
          }
        }
        .padding(1.5)
        .background(Theme.card, in: .circle)
        .offset(x: 2, y: 2)
      }
  }
}

/// A small arc turning at a constant speed, the desktop's working mark.
private struct Spinner: View {
  @State private var turning = false

  var body: some View {
    Circle()
      .trim(from: 0, to: 0.7)
      .stroke(Theme.foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
      .frame(width: 7, height: 7)
      .rotationEffect(.degrees(turning ? 360 : 0))
      .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
      .onAppear { turning = true }
  }
}

/// A one-line note with an icon and a close button.
private struct NoteCapsule: View {
  let icon: String
  let text: String
  let dismiss: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: icon)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.muted)
      Text(text)
      Button(action: dismiss) {
        Image(systemName: "xmark")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(Theme.muted)
          .frame(width: 28, height: 28)
          .contentShape(.rect)
      }
      .buttonStyle(PressableStyle(scale: 0.85))
      .accessibilityLabel("Dismiss")
    }
    .padding(.leading, 12)
    .padding(.trailing, 4)
    .modifier(CapsuleChrome())
  }
}
