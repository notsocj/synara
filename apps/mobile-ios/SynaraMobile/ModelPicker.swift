import SwiftUI
import SynaraKit

/// A provider's logo, as the desktop draws it. A second account of the same provider gets a
/// small dot so it reads apart from the default one (Claude Team next to Claude Personal).
struct ProviderMark: View {
  let provider: String
  var dotted = false
  var size: CGFloat = 18
  private static let oneColor: Set = ["codex", "grok", "cursor", "devin", "droid", "pi"]

  var body: some View {
    Group {
      if UIImage(named: "provider-\(provider)") != nil {
        // One-color logos follow the text color, so they read in light mode too.
        Image("provider-\(provider)")
          .renderingMode(Self.oneColor.contains(provider) ? .template : .original)
          .resizable().scaledToFit()
          .foregroundStyle(Theme.foreground)
      } else {
        SolarIcon("model", size: size).foregroundStyle(Theme.foreground)
      }
    }
    .frame(width: size, height: size)
    .overlay(alignment: .topTrailing) {
      if dotted {
        Circle()
          .fill(Theme.muted)
          .frame(width: size * 0.36, height: size * 0.36)
          // Cut out of the logo by a ring of the surface behind it.
          .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1.5))
          .offset(x: size * 0.16, y: -size * 0.12)
      }
    }
    .accessibilityHidden(true)
  }
}

extension AppModel {
  /// Whether an account is a second one of its provider, drawn with a dot like the desktop.
  func isSiblingAccount(provider: String, instanceId: String) -> Bool {
    instanceId != provider && accounts.contains { $0.provider == provider && $0.instanceId != instanceId }
  }
}

/// The chip under the message field: the chat's model and reasoning level. Tap to change them.
struct ModelChip: View {
  @Bindable var model: ThreadModel
  @Environment(AppModel.self) private var app
  @State private var isPicking = false

  var body: some View {
    if let selection = model.modelSelection {
      Button { isPicking = true } label: {
        HStack(spacing: 7) {
          ProviderMark(
            provider: selection.provider,
            dotted: app.isSiblingAccount(provider: selection.provider, instanceId: selection.accountId),
            size: 16)
          Text(model.modelTitle(selection))
            .foregroundStyle(Theme.foreground.opacity(0.92))
          if let effort = model.effortTitle(selection) {
            Text(effort).foregroundStyle(Theme.muted)
          }
        }
        .font(.system(size: 15))
        .lineLimit(1)
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 36)
        .background(Theme.surfaceRaised, in: .capsule)
        .contentTransition(.opacity)
        .animation(Theme.quick, value: selection)
      }
      .buttonStyle(PressableStyle(scale: 0.95))
      .accessibilityLabel("Model: \(model.modelTitle(selection))\(model.effortTitle(selection).map { ", \($0) reasoning" } ?? "")")
      .accessibilityHint("Changes the model for your next message")
      .sheet(isPresented: $isPicking) {
        ModelPicker(model: model)
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.visible)
          .presentationBackground(Theme.background)
          .presentationCornerRadius(28)
      }
    }
  }
}

/// Every signed-in account and its models, plus the chosen model's reasoning levels. Accounts
/// are logo tabs like the desktop picker; the open one spells out its name. A model on another
/// account hands the chat to it with the next message.
private struct ModelPicker: View {
  @Bindable var model: ThreadModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var pills
  /// The account whose models show; starts on the one the next message runs on.
  @State private var browsing: String?

  struct Account: Identifiable {
    let id: String
    let provider: String
    let instanceId: String?
    let name: String
    let dotted: Bool
  }

  /// Every usable account in the desktop's order, plus the chat's own if it isn't listed.
  private var accounts: [Account] {
    var accounts = app.usableAccounts.map {
      Account(id: $0.instanceId, provider: $0.provider, instanceId: $0.instanceId, name: $0.name,
              dotted: app.isSiblingAccount(provider: $0.provider, instanceId: $0.instanceId))
    }
    if let own = model.state.modelSelection, !accounts.contains(where: { $0.id == own.accountId }) {
      accounts.insert(
        Account(id: own.accountId, provider: own.provider, instanceId: own.instanceId,
                name: app.account(own.accountId)?.name ?? own.provider, dotted: false), at: 0)
    }
    return accounts
  }

  var body: some View {
    let selection = model.modelSelection
    let accounts = self.accounts
    let shown = accounts.first { $0.id == (browsing ?? selection?.accountId) } ?? accounts.first

    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        header(selection)

        if accounts.count > 1, let shown {
          accountTabs(accounts, open: shown.id)
            .padding(.top, 18)
        }

        if let selection, let effort = model.option(for: selection)?.effort,
          let choices = effort.options, !choices.isEmpty
        {
          sectionTitle(effort.label ?? "Reasoning")
          effortChoices(choices, descriptor: effort, selection: selection)
        }

        if let shown {
          modelList(shown, selection: selection)
            .id(shown.id)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
        }
      }
      .padding(.bottom, 28)
    }
    .scrollIndicators(.hidden)
    .animation(Theme.quick, value: shown?.id)
    .sensoryFeedback(.selection, trigger: selection)
    .sensoryFeedback(.selection, trigger: browsing)
    .task { await model.loadAllModels(using: app) }
  }

  private func header(_ selection: ModelSelection?) -> some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Model")
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(Theme.foreground)
        if let selection {
          let name = app.account(selection.accountId)?.name ?? selection.provider
          Text(model.switchesAccount ? "Your next message moves this chat to \(name)" : "This chat runs on \(name)")
            .font(.system(size: 14))
            .foregroundStyle(model.switchesAccount ? Theme.warning : Theme.muted)
            .contentTransition(.opacity)
            .animation(Theme.quick, value: model.switchesAccount)
        }
      }
      Spacer()
      Button("Done") { dismiss() }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Theme.foreground)
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
  }

  /// Logo tabs, one per account. Only the open tab spells its name out, so many accounts still
  /// fit; one pill slides between them.
  private func accountTabs(_ accounts: [Account], open: String) -> some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: 2) {
          ForEach(accounts) { account in
            let isOpen = account.id == open
            Button {
              withAnimation(.spring(duration: 0.28, bounce: 0)) { browsing = account.id }
              withAnimation(Theme.quick) { proxy.scrollTo(account.id, anchor: .center) }
            } label: {
              HStack(spacing: 8) {
                ProviderMark(provider: account.provider, dotted: account.dotted, size: 20)
                if isOpen {
                  Text(account.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(.opacity)
                }
              }
              .padding(.horizontal, isOpen ? 14 : 12)
              .frame(minWidth: 44, minHeight: 40)
              .background {
                if isOpen {
                  Capsule()
                    .fill(Theme.surfaceRaised)
                    .overlay(Capsule().strokeBorder(Theme.border))
                    .matchedGeometryEffect(id: "account", in: pills)
                }
              }
              .contentShape(.capsule)
            }
            .buttonStyle(PressableStyle(scale: 0.94))
            .id(account.id)
            .accessibilityLabel(account.name)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
          }
        }
        .padding(4)
        .background(Theme.surface, in: .capsule)
        .padding(.horizontal, 16)
      }
      .scrollIndicators(.hidden)
      .onAppear { proxy.scrollTo(open, anchor: .center) }
    }
  }

  private func modelList(_ account: Account, selection: ModelSelection?) -> some View {
    let options = model.catalogs[account.id]
    let isOwn = account.id == (model.state.modelSelection ?? selection)?.accountId
    let chosen: ModelOption? =
      if let selection, selection.accountId == account.id, let options {
        ModelOption.find(selection.model, in: options)
      } else { nil }

    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        sectionTitle("Model")
        if !isOwn {
          Text("Switches this chat to \(account.name)")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.faint)
            .lineLimit(1)
        }
      }

      Group {
        if let options, !options.isEmpty {
          VStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
              if index > 0 {
                Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 16)
              }
              let isSelected = option.slug == chosen?.slug
              Button {
                model.pick(option, provider: account.provider, instanceId: account.instanceId, accountName: account.name)
              } label: {
                ModelRow(option: option, isSelected: isSelected)
              }
              .buttonStyle(RowPressStyle())
              .accessibilityAddTraits(isSelected ? .isSelected : [])
              .accessibilityHint(isOwn ? "" : "Moves this chat to \(account.name)")
            }
          }
        } else if let error = model.catalogErrors[account.id] {
          Text(error)
            .font(.system(size: 14))
            .foregroundStyle(Theme.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        } else if options?.isEmpty == true {
          Text("No models offered")
            .font(.system(size: 15))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        } else {
          // Placeholder rows hold the list's shape while the Mac answers.
          VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { _ in
              ModelRow(option: .placeholder, isSelected: false).redacted(reason: .placeholder)
            }
          }
          .opacity(0.5)
        }
      }
      .background(Theme.surface, in: .rect(cornerRadius: 18, style: .continuous))
      .clipShape(.rect(cornerRadius: 18, style: .continuous))
      .padding(.horizontal, 16)
    }
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(Theme.muted)
      .textCase(.uppercase)
      .padding(.leading, 24)
      .padding(.top, 24)
      .padding(.bottom, 8)
      .accessibilityAddTraits(.isHeader)
  }

  private func effortChoices(
    _ choices: [OptionDescriptor.Choice], descriptor: OptionDescriptor, selection: ModelSelection
  ) -> some View {
    let chosen = selection.options?[descriptor.id]?.string ?? descriptor.defaultChoice?.id
    return ScrollView(.horizontal) {
      HStack(spacing: 2) {
        ForEach(choices) { choice in
          let isChosen = choice.id == chosen
          Button {
            withAnimation(.spring(duration: 0.28, bounce: 0)) { model.pickEffort(choice.id, descriptor: descriptor) }
          } label: {
            Text(choice.title)
              .font(.system(size: 15, weight: isChosen ? .semibold : .regular))
              .foregroundStyle(isChosen ? Theme.onForeground : Theme.foreground.opacity(0.85))
              .padding(.horizontal, 14)
              .frame(height: 36)
              .background {
                if isChosen {
                  Capsule().fill(Theme.foreground).matchedGeometryEffect(id: "effort", in: pills)
                }
              }
              .contentShape(.capsule)
          }
          .buttonStyle(PressableStyle(scale: 0.95))
          .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
      }
      .padding(4)
      .background(Theme.surface, in: .capsule)
      .padding(.horizontal, 16)
    }
    .scrollIndicators(.hidden)
  }
}

/// A list row presses by dimming its background, like a grouped iOS list.
struct RowPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(configuration.isPressed ? Theme.selection : .clear)
      .animation(configuration.isPressed ? nil : Theme.quick, value: configuration.isPressed)
  }
}

private struct ModelRow: View {
  let option: ModelOption
  let isSelected: Bool

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(option.title)
          .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(Theme.foreground)
        if let resolved = option.resolvedModel, resolved != option.slug, resolved != option.title {
          Text(resolved)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Theme.faint)
        }
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      ZStack {
        if isSelected {
          SolarIcon("check", size: 22)
            .foregroundStyle(Theme.foreground)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
      }
      .frame(width: 22)
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 54)
    .contentShape(.rect)
    .animation(Theme.quick, value: isSelected)
  }
}

private extension ModelOption {
  static let placeholder = try! JSONValue.object(["slug": "placeholder", "name": "Model name here"]).decode(ModelOption.self)
}
