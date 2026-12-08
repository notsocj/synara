import SwiftUI
import SynaraKit

struct ProjectsView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    NavigationStack {
      List(model.shell.sortedProjects) { project in
        NavigationLink(value: project) {
          VStack(alignment: .leading, spacing: 2) {
            Text(project.title).font(.headline)
            Text(project.workspaceRoot)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.head)
          }
        }
      }
      .overlay {
        if model.shell.projects.isEmpty {
          if model.status == .connected {
            ContentUnavailableView("No Projects", systemImage: "folder")
          } else {
            ProgressView("Loading projects…")
          }
        }
      }
      .navigationTitle("Synara")
      .navigationDestination(for: Project.self) { ThreadsView(project: $0) }
      .navigationDestination(for: ThreadSummary.self) { thread in
        if let connection = model.connection {
          ThreadView(model: ThreadModel(threadId: thread.id, connection: connection), title: thread.title)
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { ConnectionBadge(status: model.status) }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button("Reconnect", systemImage: "arrow.clockwise") { Task { await model.connect() } }
            Button("Unpair This iPhone", systemImage: "xmark.circle", role: .destructive) { model.unpair() }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
        }
      }
      .refreshable { await model.connect() }
    }
  }
}

struct ThreadsView: View {
  @Environment(AppModel.self) private var model
  let project: Project

  var body: some View {
    List(model.shell.threads(in: project.id)) { thread in
      NavigationLink(value: thread) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(thread.title).lineLimit(2)
            if let provider = thread.session?.providerName {
              Text(provider).font(.caption).foregroundStyle(.secondary)
            }
          }
          Spacer()
          if thread.hasPendingApprovals == true {
            Image(systemName: "hand.raised.fill")
              .foregroundStyle(.orange)
              .accessibilityLabel("Waiting for approval")
          } else if thread.isRunning {
            ProgressView().accessibilityLabel("Working")
          }
        }
      }
    }
    .overlay {
      if model.shell.threads(in: project.id).isEmpty {
        ContentUnavailableView("No Chats", systemImage: "bubble.left.and.bubble.right")
      }
    }
    .navigationTitle(project.title)
  }
}

struct ConnectionBadge: View {
  let status: AppModel.Status

  var body: some View {
    switch status {
    case .connected:
      Label("Connected", systemImage: "circle.fill").foregroundStyle(.green)
        .labelStyle(.iconOnly).font(.caption2)
    case .connecting, .unpaired:
      ProgressView().controlSize(.small)
    case .failed:
      Label("Disconnected", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
        .labelStyle(.iconOnly)
    }
  }
}
