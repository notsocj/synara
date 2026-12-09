import SwiftUI
import SynaraKit

/// The drawer: home, the chats that need you, recent chats and every project, with search and
/// the connection floating over the bottom. No dividers; space and type do the grouping.
struct SidebarView: View {
  @Environment(AppModel.self) private var model
  let selectedThreadId: String
  let select: (ThreadSummary) -> Void
  let goHome: () -> Void
  let openSettings: () -> Void
  @State private var query = ""
  @State private var expanded: Set<String> = []
  @State private var isShowingUsage = false
  /// Folded section titles, remembered across launches.
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("collapsedSidebarSections") private var collapsedRaw = ""

  private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

  private func toggle(_ section: String) {
    var sections = collapsed
    if !sections.insert(section).inserted { sections.remove(section) }
    withAnimation(Theme.enter) { collapsedRaw = sections.sorted().joined(separator: ",") }
  }

  private var shell: ShellState { model.shell }
  private var isHome: Bool { shell.threads[selectedThreadId] == nil }

  var body: some View {
    ScrollView {
      // Not lazy: a lazy stack keeps a stale offset when a section folds, leaving a gap on top.
      VStack(alignment: .leading, spacing: 2) {
        if query.isEmpty {
          browse
        } else {
          results
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 10)
      .padding(.bottom, 24)
      .animation(Theme.quick, value: query.isEmpty)
    }
    .scrollIndicators(.hidden)
    .scrollDismissesKeyboard(.immediately)
    // The list scrolls under the floating bar and blurs out behind it.
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 6) {
        UsageRings { isShowingUsage = true }
        HStack(spacing: 10) {
          SearchField(text: $query)
          SettingsButton(action: openSettings)
        }
        .padding(.horizontal, 14)
      }
      .padding(.top, 10)
      .padding(.bottom, 6)
      .background { EdgeBlur(edge: .bottom).padding(.top, -28) }
    }
    .background { SidebarBackground() }
    .sheet(isPresented: $isShowingUsage) {
      UsageSheet()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
        .presentationCornerRadius(28)
    }
    .onAppear {
      if let thread = shell.threads[selectedThreadId] { expanded.insert(thread.projectId) }
    }
  }

  @ViewBuilder private var browse: some View {
    Button(action: goHome) {
      NavRow(title: "Home", icon: "home", isSelected: isHome)
    }
    .buttonStyle(PressableStyle(scale: 0.98))


    let active = shell.recentThreads.filter { $0.isRunning || $0.hasPendingApprovals == true }
    if !active.isEmpty {
      sectionHeader("Active", count: active.count)
      if !collapsed.contains("Active") {
        ForEach(Array(active.enumerated()), id: \.element.id) { index, thread in
          chatRow(thread).transition(rowTransition(index))
        }
      }
    }

    // A chat shows once in the top sections; a repeated id would confuse the row transitions.
    let activeIds = Set(active.map(\.id))
    sectionHeader("Chats")
    if !collapsed.contains("Chats") {
      let chats = Array(shell.recentThreads.filter { !activeIds.contains($0.id) }.prefix(8))
      ForEach(Array(chats.enumerated()), id: \.element.id) { index, thread in
        chatRow(thread).transition(rowTransition(index))
      }
    }

    sectionHeader("Projects", count: shell.sortedProjects.count)
    if !collapsed.contains("Projects") { projects }
  }

  @ViewBuilder private var projects: some View {
    ForEach(shell.sortedProjects) { project in
      let threads = shell.threads(in: project.id)
      let isOpen = expanded.contains(project.id)
      Button {
        withAnimation(Theme.enter) {
          if isOpen { expanded.remove(project.id) } else { expanded.insert(project.id) }
        }
      } label: {
        ProjectRow(title: project.title, count: threads.count, isOpen: isOpen)
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      .accessibilityHint(isOpen ? "Hides its chats" : "Shows its chats")

      if isOpen {
        // Prefixed ids: these chats can also be listed above.
        ForEach(Array(threads.enumerated()), id: \.element.projectRowId) { index, thread in
          chatRow(thread)
            .padding(.leading, 34)
            .transition(rowTransition(index))
        }
      }
    }
  }

  /// Rows drop in from just above the header, one after another, as a section opens; they
  /// leave together and faster, since closing is the system answering, not something to watch.
  private func rowTransition(_ index: Int) -> AnyTransition {
    let enter = reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: -10))
    return .asymmetric(
      insertion: enter.animation(Theme.enter.delay(min(Double(index), 8) * 0.03)),
      removal: .opacity.animation(.easeOut(duration: 0.14)))
  }

  private func sectionHeader(_ title: String, count: Int? = nil) -> some View {
    let isFolded = collapsed.contains(title)
    return Button { toggle(title) } label: {
      SectionHeader(title: title, count: isFolded ? count : nil, isFolded: isFolded)
    }
    .buttonStyle(PressableStyle(scale: 0.98))
    .accessibilityHint(isFolded ? "Shows this section" : "Hides this section")
  }

  @ViewBuilder private var results: some View {
    let matches = shell.recentThreads.filter { $0.title.localizedCaseInsensitiveContains(query) }
    if matches.isEmpty {
      Text("No chats match “\(query)”")
        .font(.system(size: 16))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 14)
        .padding(.top, 12)
    }
    ForEach(matches) { chatRow($0) }
  }

  private func chatRow(_ thread: ThreadSummary) -> some View {
    Button { select(thread) } label: {
      ChatRow(title: thread.title, isSelected: thread.id == selectedThreadId) {
        ThreadStatusMark(thread: thread)
      }
    }
    .buttonStyle(PressableStyle(scale: 0.98))
  }
}

private extension ThreadSummary {
  var projectRowId: String { "project-\(id)" }
}

/// The drawer's near-black. Its glow is drawn by the shell across the whole screen, so it
/// fades over the chat too and the two meet without an edge.
private struct SidebarBackground: View {
  var body: some View { Theme.sidebar.ignoresSafeArea() }
}

/// Two faint glows that give the open drawer depth.
struct DrawerGlow: View {
  var body: some View {
    ZStack {
      RadialGradient(
        colors: [Color(red: 0.4, green: 0.5, blue: 1).opacity(0.13), .clear],
        center: UnitPoint(x: 0.05, y: 0.05), startRadius: 0, endRadius: 420)
      RadialGradient(
        colors: [Color(red: 1, green: 0.6, blue: 0.35).opacity(0.07), .clear],
        center: UnitPoint(x: 0.8, y: 0.85), startRadius: 0, endRadius: 480)
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }
}

private struct NavRow: View {
  let title: String
  let icon: String
  let isSelected: Bool

  var body: some View {
    HStack(spacing: 14) {
      SolarIcon(icon, size: 25)
      Text(title).font(.system(size: 19, weight: .medium))
      Spacer(minLength: 0)
    }
    .foregroundStyle(Theme.foreground)
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(isSelected ? Theme.selection : .clear, in: .rect(cornerRadius: 16, style: .continuous))
    .animation(Theme.quick, value: isSelected)
  }
}

/// A section title with a chevron that folds the section. Folded, it shows how many it hides.
private struct SectionHeader: View {
  let title: String
  let count: Int?
  let isFolded: Bool

  var body: some View {
    HStack(spacing: 6) {
      Text(title)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Theme.foreground)
      SolarIcon("chevron-right", size: 14)
        .foregroundStyle(Theme.faint)
        .rotationEffect(.degrees(isFolded ? 0 : 90))
      if let count {
        Text("\(count)")
          .font(.system(size: 14).monospacedDigit())
          .foregroundStyle(Theme.faint)
          .transition(.opacity)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.top, 26)
    .padding(.bottom, 6)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

private struct ChatRow<Trailing: View>: View {
  let title: String
  let isSelected: Bool
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: 10) {
      Text(title)
        .font(.system(size: 17))
        .foregroundStyle(isSelected ? Theme.foreground : Theme.foreground.opacity(0.88))
        .lineLimit(1)
      Spacer(minLength: 8)
      trailing
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .background(isSelected ? Theme.selection : .clear, in: .rect(cornerRadius: 14, style: .continuous))
    .animation(Theme.quick, value: isSelected)
  }
}

private struct ProjectRow: View {
  let title: String
  let count: Int
  let isOpen: Bool

  var body: some View {
    HStack(spacing: 12) {
      SolarIcon(isOpen ? "folder-open" : "folder", size: 22)
        .foregroundStyle(Theme.muted)
        .contentTransition(.opacity)
      Text(title)
        .font(.system(size: 17))
        .foregroundStyle(Theme.foreground.opacity(0.88))
        .lineLimit(1)
      Spacer(minLength: 8)
      Text("\(count)")
        .font(.system(size: 14).monospacedDigit())
        .foregroundStyle(Theme.faint)
      SolarIcon("chevron-right", size: 16)
        .foregroundStyle(Theme.faint)
        .rotationEffect(.degrees(isOpen ? 90 : 0))
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .animation(Theme.quick, value: isOpen)
  }
}

/// A frosted search capsule floating over the bottom of the drawer.
private struct SearchField: View {
  @Binding var text: String

  var body: some View {
    HStack(spacing: 10) {
      SolarIcon("search", size: 20).foregroundStyle(Theme.muted)
      TextField("", text: $text, prompt: Text("Search chats").foregroundStyle(Theme.faint))
        .font(.system(size: 17))
        .foregroundStyle(Theme.foreground)
        .tint(Theme.foreground)
        .submitLabel(.search)
        .autocorrectionDisabled()
      if !text.isEmpty {
        Button { text = "" } label: {
          SolarIcon("failed", size: 20).foregroundStyle(Theme.muted)
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel("Clear search")
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 50)
    .background(Theme.surfaceRaised, in: .capsule)
    .background(.ultraThinMaterial, in: .capsule)
    .animation(Theme.quick, value: text.isEmpty)
  }
}

/// A glass circle that opens Settings. A dot on it shows when the link to the Mac is down.
private struct SettingsButton: View {
  @Environment(AppModel.self) private var model
  let action: () -> Void

  private var issue: Color? {
    switch model.status {
    case .connected: nil
    case .connecting, .unpaired: Theme.warning
    case .failed: Theme.danger
    }
  }

  var body: some View {
    Button(action: action) {
      SolarIcon("settings", size: 22)
        .foregroundStyle(Theme.foreground)
        .frame(width: 50, height: 50)
        .background(Theme.surfaceRaised, in: .circle)
        .background(.ultraThinMaterial, in: .circle)
        .overlay(alignment: .topTrailing) {
          if let issue {
            Circle()
              .fill(issue)
              .frame(width: 11, height: 11)
              .overlay(Circle().strokeBorder(Theme.sidebar, lineWidth: 2))
              .offset(x: -3, y: 3)
              .transition(.scale(scale: 0.6).combined(with: .opacity))
          }
        }
        .animation(Theme.quick, value: model.status)
    }
    .buttonStyle(PressableStyle(scale: 0.92))
    .accessibilityLabel(issue == nil ? "Settings" : "Settings, not connected")
  }
}
