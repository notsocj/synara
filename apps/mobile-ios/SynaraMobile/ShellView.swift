import SwiftUI
import SynaraKit
import UIKit

/// The paired app: one chat on screen, and a full-screen sidebar of projects and chats that
/// cross-fades over it.
struct ShellView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("selectedThreadId") private var selectedThreadId = ""
  @State private var isDrawerOpen = false
  @State private var isShowingSettings = false
  @State private var drag: CGFloat = 0
  @State private var dragState = DragState.idle

  private enum DragState { case idle, tracking }

  var body: some View {
    GeometryReader { proxy in
      // Like ChatGPT: the sidebar fills the screen and the two cross-fade through a blur, so
      // there is no panel edge. A swipe across most of the screen opens or closes it, except one
      // that starts on something that scrolls sideways.
      let travel = proxy.size.width * 0.6
      let progress = min(drawerProgress(width: travel), 1)

      ZStack {
        main
          .background { Theme.background.ignoresSafeArea() }
          .blur(radius: reduceMotion || progress == 0 ? 0 : 14 * progress)
          .opacity(1 - progress)
          .allowsHitTesting(!isDrawerOpen)
          .accessibilityHidden(isDrawerOpen)

        SidebarView(
          selectedThreadId: selectedThreadId,
          select: { open($0.id) },
          goHome: { open("") },
          openSettings: { isShowingSettings = true }
        )
        // It drifts in from the left and sharpens as it arrives; it leaves the same way.
        .blur(radius: reduceMotion || progress == 1 ? 0 : 10 * (1 - progress))
        .offset(x: reduceMotion ? 0 : -28 * (1 - progress))
        .opacity(progress)
        .allowsHitTesting(isDrawerOpen)
        .accessibilityHidden(!isDrawerOpen)
        .accessibilityAction(.escape) { setDrawer(false) }
      }
      .overlay { DrawerGlow().opacity(progress) }
      .background(Theme.sidebar)
      .gesture(drawerDrag(width: travel))
      .sheet(isPresented: $isShowingSettings) {
        SettingsView()
          .presentationBackground(Theme.background)
          .presentationCornerRadius(28)
      }
      .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: isDrawerOpen)
    }
  }

  // MARK: Main column

  private var selectedThread: ThreadSummary? { model.shell.threads[selectedThreadId] }

  private var main: some View {
    ZStack {
        if let thread = selectedThread, let connection = model.connection {
          ThreadView(model: ThreadModel(
            threadId: thread.id, workspaceRoot: model.shell.projects[thread.projectId]?.workspaceRoot,
            connection: connection), openThread: { open($0) })
            // A new connection or a new chat gets a fresh subscription.
            .id("\(thread.id)-\(ObjectIdentifier(connection).hashValue)")
            .transition(.opacity)
        } else {
          HomeView(open: { open($0.id) })
            .transition(.opacity)
        }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(Theme.quick, value: selectedThreadId)
    // The chat scrolls under the bar and blurs out instead of meeting a hard edge.
    .safeAreaInset(edge: .top, spacing: 0) {
      TopBar(
        title: selectedThread?.title,
        subtitle: selectedThread.flatMap { model.shell.projects[$0.projectId]?.title },
        status: model.status,
        openDrawer: { setDrawer(true) },
        openSettings: { isShowingSettings = true }
      )
      .background { EdgeBlur().padding(.bottom, -36) }
    }
  }

  // MARK: Drawer

  private func open(_ threadId: String) {
    selectedThreadId = threadId
    setDrawer(false)
  }

  private func setDrawer(_ open: Bool) {
    if open { dismissKeyboard() }
    withAnimation(reduceMotion ? Theme.quick : Theme.drawerSpring) { isDrawerOpen = open }
  }

  private func drawerProgress(width: CGFloat) -> CGFloat {
    var x = (isDrawerOpen ? width : 0) + (dragState == .tracking ? drag : 0)
    // Past the open edge the drawer resists instead of hitting a wall.
    if x > width { x = width + (x - width) * 0.12 }
    return max(0, x) / width
  }

  private func drawerDrag(width: CGFloat) -> DrawerPan {
    DrawerPan(
      // Only a mostly horizontal pan toward the closed side claims the touch; anything else scrolls.
      shouldBegin: { velocity, translation, onSidewaysScroller in
        if isDrawerOpen {
          return abs(velocity.x) > abs(velocity.y) * 1.3 && velocity.x < 0
        }
        // A swipe that starts on a code block, wide table or other sideways scroller scrolls it.
        if onSidewaysScroller { return false }
        // Opening forgives a thumb's diagonal start: rightward and no steeper than about 50°,
        // judged by where the finger went as well as how it was moving at that instant.
        let rightward = { (p: CGPoint) in p.x > 0 && p.x >= abs(p.y) * 0.8 }
        return rightward(velocity) || rightward(translation)
      },
      onChanged: { translation in
        if dragState != .tracking {
          dragState = .tracking
          dismissKeyboard()
        }
        drag = translation
      },
      onEnded: { translation, velocityX in
        let base: CGFloat = isDrawerOpen ? width : 0
        let current = min(max(base + translation, 0), width)
        // A quick flick decides, not only how far the finger went.
        let projected = base + translation + velocityX * 0.2
        let shouldOpen = projected > width / 2
        let target: CGFloat = shouldOpen ? width : 0
        let remaining = target - current
        let velocity = abs(remaining) > 1 ? min(max(velocityX / remaining, 0), 12) : 0
        let animation: Animation =
          reduceMotion ? Theme.quick : .interpolatingSpring(duration: 0.34, bounce: 0, initialVelocity: velocity)
        withAnimation(animation) {
          isDrawerOpen = shouldOpen
          drag = 0
          dragState = .idle
        }
      }
    )
  }

  private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
  }
}

/// A UIKit pan for the drawer. Unlike a SwiftUI drag, once it begins it cancels the touch for
/// whatever is under the finger, so swiping across a chat row doesn't also open that chat.
struct DrawerPan: UIGestureRecognizerRepresentable {
  let shouldBegin: (_ velocity: CGPoint, _ translation: CGPoint, _ onSidewaysScroller: Bool) -> Bool
  let onChanged: (CGFloat) -> Void
  let onEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.delegate = context.coordinator
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
    context.coordinator.shouldBegin = shouldBegin
  }

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    let view = recognizer.view
    switch recognizer.state {
    case .began, .changed:
      onChanged(recognizer.translation(in: view).x)
    case .ended, .cancelled, .failed:
      onEnded(recognizer.translation(in: view).x, recognizer.velocity(in: view).x)
    default:
      break
    }
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var shouldBegin: (CGPoint, CGPoint, Bool) -> Bool = { _, _, _ in false }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
      let translation = pan.translation(in: view)
      let start = pan.location(in: view) - translation
      return shouldBegin(pan.velocity(in: view), translation, Self.sidewaysScroller(at: start, in: view))
    }

    /// Whether the touch landed inside a scroll view that has more content to its sides.
    private static func sidewaysScroller(at point: CGPoint, in root: UIView) -> Bool {
      var view = root.hitTest(point, with: nil)
      while let current = view, current !== root {
        if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 {
          return true
        }
        view = current.superview
      }
      return false
    }

    /// Vertical scrolling must wait for the drawer pan to decline a mostly horizontal swipe.
    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      other.view is UIScrollView
    }
  }
}

// MARK: - Top bar

private struct TopBar: View {
  @Environment(AppModel.self) private var model
  @State private var isConfirmingUnpair = false
  let title: String?
  let subtitle: String?
  let status: AppModel.Status
  let openDrawer: () -> Void
  let openSettings: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Button(action: openDrawer) {
        CircleButtonLabel { DrawerGlyph() }
      }
      .buttonStyle(PressableStyle(scale: 0.92))
      .accessibilityLabel("Projects and chats")

      VStack(spacing: 1) {
        if let title {
          Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.foreground)
          if let subtitle {
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted)
          }
        }
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity)
      .contentTransition(.opacity)
      .animation(Theme.quick, value: title)

      Menu {
        Button(action: openSettings) { Label("Settings", image: "solar-settings") }
        Button { Task { await model.connect() } } label: { Label("Reconnect", image: "solar-refresh") }
        Button(role: .destructive) { isConfirmingUnpair = true } label: { Label("Unpair This iPhone", image: "solar-unpair") }
      } label: {
        CircleButtonLabel {
          SolarIcon("more", size: 22)
        }
        .overlay(alignment: .topTrailing) {
          if status != .connected {
            Circle()
              .fill(status == .connecting ? Theme.warning : Theme.danger)
              .frame(width: 10, height: 10)
              .overlay(Circle().strokeBorder(Theme.background, lineWidth: 2))
              .transition(.scale(scale: 0.6).combined(with: .opacity))
          }
        }
        .animation(Theme.quick, value: status)
      }
      .accessibilityLabel(status == .connected ? "More" : "More, not connected")
      .confirmsUnpair($isConfirmingUnpair) { model.unpair() }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 6)
  }
}

// MARK: - Home

/// Shown when no chat is open: a greeting by time of day, then the chats you were last in,
/// grouped in one card so the screen reads as a list, not a stack of buttons.
private struct HomeView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let open: (ThreadSummary) -> Void
  @State private var appeared = false

  private var recent: [ThreadSummary] { Array(model.shell.recentThreads.prefix(6)) }
  private var isLoading: Bool { model.shell.threads.isEmpty && model.status != .connected }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 28) {
        VStack(alignment: .leading, spacing: 6) {
          Text(Self.greeting(for: .now))
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(Theme.foreground)
          Text(subtitle)
            .font(.system(size: 17))
            .foregroundStyle(Theme.muted)
            .contentTransition(.opacity)
        }
        .padding(.horizontal, 6)
        .entrance(appeared, delay: 0, reduceMotion: reduceMotion)

        VStack(alignment: .leading, spacing: 10) {
          Text("Recent")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.faint)
            .textCase(.uppercase)
            .padding(.horizontal, 6)
          list
        }
        .entrance(appeared, delay: 0.06, reduceMotion: reduceMotion)
      }
      .padding(.horizontal, 16)
      .padding(.top, 36)
      .padding(.bottom, 40)
    }
    .scrollBounceBehavior(.basedOnSize)
    .onAppear { withAnimation(Theme.enter) { appeared = true } }
  }

  private var subtitle: String {
    let waiting = model.shell.recentThreads.filter { $0.workStatus == .needsYou }.count
    let working = model.shell.recentThreads.filter { $0.workStatus == .running }.count
    if waiting > 0 { return waiting == 1 ? "1 chat needs you" : "\(waiting) chats need you" }
    if working > 0 { return working == 1 ? "1 chat is working" : "\(working) chats are working" }
    return "Pick up where you left off"
  }

  @ViewBuilder private var list: some View {
    VStack(spacing: 0) {
      if isLoading {
        ForEach(0..<3, id: \.self) { index in
          RecentRow(title: "Loading a recent chat", detail: "project · now", provider: nil, status: nil)
            .redacted(reason: .placeholder)
          if index < 2 { divider }
        }
      } else if recent.isEmpty {
        Text("No chats yet. Start one on your Mac.")
          .font(.system(size: 15))
          .foregroundStyle(Theme.muted)
          .frame(maxWidth: .infinity, minHeight: 64)
      } else {
        ForEach(Array(recent.enumerated()), id: \.element.id) { index, thread in
          Button { open(thread) } label: {
            RecentRow(
              title: thread.title,
              detail: detail(for: thread),
              provider: thread.modelSelection?.provider,
              status: thread)
          }
          .buttonStyle(RowPressStyle())
          if index < recent.count - 1 { divider }
        }
      }
    }
    .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border))
    .clipShape(.rect(cornerRadius: 20, style: .continuous))
    .animation(Theme.quick, value: recent.map(\.id))
  }

  private var divider: some View {
    Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 62)
  }

  private func detail(for thread: ThreadSummary) -> String {
    let project = model.shell.projects[thread.projectId]?.title
    let when = Self.date(thread.updatedAt).map { Self.ago($0) }
    return [project, when].compactMap { $0 }.joined(separator: " · ")
  }

  static func greeting(for date: Date) -> String {
    switch Calendar.current.component(.hour, from: date) {
    case 5..<12: "Good morning"
    case 12..<17: "Good afternoon"
    case 17..<22: "Good evening"
    default: "Still up?"
    }
  }

  static func date(_ iso: String) -> Date? {
    (try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
      ?? (try? Date(iso, strategy: .iso8601))
  }

  static func ago(_ date: Date) -> String {
    if Date.now.timeIntervalSince(date) < 60 { return "now" }
    return date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
  }
}

private extension View {
  /// Fades and lifts in once, after `delay`. Reduce Motion keeps the fade and drops the lift.
  func entrance(_ shown: Bool, delay: Double, reduceMotion: Bool) -> some View {
    opacity(shown ? 1 : 0)
      .offset(y: shown || reduceMotion ? 0 : 10)
      .animation(Theme.enter.delay(delay), value: shown)
  }
}

private struct RecentRow: View {
  let title: String
  let detail: String
  let provider: String?
  let status: ThreadSummary?

  var body: some View {
    HStack(spacing: 14) {
      Group {
        if let provider {
          ProviderMark(provider: provider, size: 18)
        } else {
          SolarIcon("chat", size: 18).foregroundStyle(Theme.muted)
        }
      }
      .frame(width: 34, height: 34)
      .background(Theme.surfaceRaised, in: .circle)

      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(Theme.foreground)
          .lineLimit(1)
        Text(detail)
          .font(.system(size: 13))
          .foregroundStyle(Theme.muted)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      if let status { ThreadStatusMark(thread: status) }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .contentShape(.rect)
  }
}

/// Orange hand while a chat waits on you; a breathing dot while it works.
struct ThreadStatusMark: View {
  let thread: ThreadSummary

  var body: some View {
    if thread.hasPendingApprovals == true {
      SolarIcon("shield", size: 16)
        .foregroundStyle(Theme.warning)
        .accessibilityLabel("Waiting for approval")
    } else if thread.isRunning {
      PulseDot(size: 7).accessibilityLabel("Working")
    }
  }
}

private extension CGPoint {
  static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
}
