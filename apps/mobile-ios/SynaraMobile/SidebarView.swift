import SwiftUI
import SynaraKit

/// The drawer: home, the chats that need you, recent chats and every project, with search and
/// the connection floating over the bottom. No dividers; space and type do the grouping.
struct SidebarView: View {
  @Environment(AppModel.self) private var model
  let selectedThreadId: String
  let select: (ThreadSummary) -> Void
  let goHome: () -> Void
  @State private var query = ""
  @State private var expanded: Set<String> = []

  private var shell: ShellState { model.shell }
  private var isHome: Bool { shell.threads[selectedThreadId] == nil }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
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
      HStack(spacing: 10) {
        SearchField(text: $query)
        ConnectionButton()
      }
      .padding(.horizontal, 14)
      .padding(.top, 10)
      .padding(.bottom, 6)
      .background { EdgeBlur(edge: .bottom).padding(.top, -28) }
    }
    .background { SidebarBackground() }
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
      SectionHeader("Active")
      ForEach(active, id: \.id) { chatRow($0) }
    }

    // A chat shows once in the top sections; a lazy list renders a repeated id blank.
    let activeIds = Set(active.map(\.id))
    SectionHeader("Chats")
    ForEach(shell.recentThreads.filter { !activeIds.contains($0.id) }.prefix(8), id: \.id) { chatRow($0) }

    SectionHeader("Projects")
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
        ForEach(threads, id: \.projectRowId) { thread in
          chatRow(thread)
            .padding(.leading, 34)
            .transition(.opacity)
        }
      }
    }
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

/// Near-black with two faint glows, so the drawer has depth without any edges.
private struct SidebarBackground: View {
  var body: some View {
    ZStack {
      Theme.sidebar
      RadialGradient(
        colors: [Color(red: 0.4, green: 0.5, blue: 1).opacity(0.13), .clear],
        center: UnitPoint(x: 0.1, y: 0.05), startRadius: 0, endRadius: 360)
      RadialGradient(
        colors: [Color(red: 1, green: 0.6, blue: 0.35).opacity(0.07), .clear],
        center: UnitPoint(x: 0.95, y: 0.85), startRadius: 0, endRadius: 420)
    }
    .ignoresSafeArea()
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

private struct SectionHeader: View {
  let title: String
  init(_ title: String) { self.title = title }

  var body: some View {
    Text(title)
      .font(.system(size: 17, weight: .semibold))
      .foregroundStyle(Theme.foreground)
      .padding(.horizontal, 14)
      .padding(.top, 26)
      .padding(.bottom, 6)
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

/// A glass circle whose dot shows the link to the Mac; tap it to reconnect when it's down.
private struct ConnectionButton: View {
  @Environment(AppModel.self) private var model

  private var state: (label: String, color: Color) {
    switch model.status {
    case .connected: ("Connected to your Mac", Theme.success)
    case .connecting, .unpaired: ("Connecting", Theme.warning)
    case .failed: ("Not connected. Tap to retry.", Theme.danger)
    }
  }

  var body: some View {
    Button { Task { await model.connect() } } label: {
      ZStack {
        if model.status == .connected {
          Circle().fill(state.color).frame(width: 10, height: 10)
        } else if case .failed = model.status {
          SolarIcon("refresh", size: 20).foregroundStyle(state.color)
        } else {
          PulseDot(color: state.color, size: 10)
        }
      }
      .frame(width: 50, height: 50)
      .background(Theme.surfaceRaised, in: .circle)
      .background(.ultraThinMaterial, in: .circle)
      .animation(Theme.quick, value: model.status)
    }
    .buttonStyle(PressableStyle(scale: 0.92))
    .disabled(model.status == .connected)
    .accessibilityLabel(state.label)
  }
}
