import SwiftUI
import SynaraKit

/// The chip under the message field: the chat's model and reasoning level. Tap to change them.
struct ModelChip: View {
  @Bindable var model: ThreadModel
  @State private var isPicking = false

  var body: some View {
    if let selection = model.modelSelection {
      Button { isPicking = true } label: {
        HStack(spacing: 6) {
          Text(model.modelTitle(selection))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.foreground.opacity(0.92))
          if let effort = model.effortTitle(selection) {
            Text(effort)
              .font(.system(size: 14))
              .foregroundStyle(Theme.muted)
          }
          SolarIcon("chevron-down", size: 12)
            .foregroundStyle(Theme.muted)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Theme.surface, in: .capsule)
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

/// Models of the chat's account and their reasoning levels. A picked model applies from the
/// next message on; the chat stays on its account, like the desktop composer.
private struct ModelPicker: View {
  @Bindable var model: ThreadModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Namespace private var effortPill

  var body: some View {
    let selection = model.modelSelection
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        header(selection)

        if let error = model.modelsError, model.models.isEmpty {
          Text(error)
            .font(.system(size: 15))
            .foregroundStyle(Theme.danger)
            .padding(.horizontal, 20)
            .padding(.top, 20)
        } else if model.models.isEmpty {
          ProgressView().tint(Theme.muted)
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        } else {
          if let selection, let current = model.models.first(where: { $0.matches(selection.model) }),
            let effort = current.effort, let choices = effort.options, !choices.isEmpty
          {
            sectionTitle(effort.label ?? "Reasoning")
            effortChoices(choices, descriptor: effort, selection: selection)
          }

          sectionTitle("Model")
          VStack(spacing: 2) {
            ForEach(model.models) { option in
              let isSelected = selection.map { option.matches($0.model) } ?? false
              Button { model.pick(option) } label: {
                ModelRow(option: option, isSelected: isSelected)
              }
              .buttonStyle(PressableStyle(scale: 0.98))
              .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
          }
          .padding(.horizontal, 10)
        }
      }
      .padding(.bottom, 24)
    }
    .scrollIndicators(.hidden)
    .sensoryFeedback(.selection, trigger: selection)
    .task { await model.loadModels(using: app) }
  }

  private func header(_ selection: ModelSelection?) -> some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Model")
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(Theme.foreground)
        if let selection {
          Text("This chat runs on \(app.account(selection.accountId)?.name ?? selection.provider)")
            .font(.system(size: 14))
            .foregroundStyle(Theme.muted)
        }
      }
      Spacer()
      Button("Done") { dismiss() }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Theme.foreground)
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .padding(.bottom, 4)
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(Theme.muted)
      .textCase(.uppercase)
      .padding(.horizontal, 24)
      .padding(.top, 22)
      .padding(.bottom, 8)
      .accessibilityAddTraits(.isHeader)
  }

  /// A row of levels with one sliding pill behind the chosen one.
  private func effortChoices(
    _ choices: [OptionDescriptor.Choice], descriptor: OptionDescriptor, selection: ModelSelection
  ) -> some View {
    let chosen = selection.options?[descriptor.id]?.string ?? descriptor.defaultChoice?.id
    return ScrollView(.horizontal) {
      HStack(spacing: 4) {
        ForEach(choices) { choice in
          let isChosen = choice.id == chosen
          Button {
            withAnimation(Theme.quick) { model.pickEffort(choice.id, descriptor: descriptor) }
          } label: {
            Text(choice.title)
              .font(.system(size: 15, weight: isChosen ? .semibold : .regular))
              .foregroundStyle(isChosen ? Color.black : Theme.foreground.opacity(0.85))
              .padding(.horizontal, 14)
              .frame(height: 36)
              .background {
                if isChosen {
                  Capsule().fill(Theme.foreground).matchedGeometryEffect(id: "pill", in: effortPill)
                }
              }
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

private struct ModelRow: View {
  let option: ModelOption
  let isSelected: Bool

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(option.title)
          .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(Theme.foreground)
        if let resolved = option.resolvedModel, resolved != option.slug, resolved != option.title {
          Text(resolved)
            .font(.system(size: 13))
            .foregroundStyle(Theme.faint)
        }
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      if isSelected {
        SolarIcon("check", size: 22)
          .foregroundStyle(Theme.foreground)
          .transition(.scale(scale: 0.8).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(isSelected ? Theme.selection : .clear, in: .rect(cornerRadius: 14, style: .continuous))
    .animation(Theme.quick, value: isSelected)
  }
}
