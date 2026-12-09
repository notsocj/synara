import SwiftUI

/// Light, Dark or System, picked from three small previews of a chat, like iOS's own Display
/// settings. One ring slides to the chosen preview.
struct AppearancePicker: View {
  @AppStorage(Appearance.storageKey) private var appearance = Appearance.fallback
  @Namespace private var ring

  var body: some View {
    HStack(spacing: 12) {
      ForEach([Appearance.light, .dark, .system]) { option in
        let isChosen = option == appearance
        Button {
          withAnimation(.spring(duration: 0.3, bounce: 0)) { appearance = option }
        } label: {
          VStack(spacing: 10) {
            ChatPreview(option: option)
              .frame(height: 104)
              .clipShape(.rect(cornerRadius: 14, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border))
              .padding(3)
              .overlay {
                if isChosen {
                  RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(Theme.foreground, lineWidth: 2)
                    .matchedGeometryEffect(id: "ring", in: ring)
                }
              }
            Text(option.title)
              .font(.system(size: 14, weight: isChosen ? .semibold : .regular))
              .foregroundStyle(isChosen ? Theme.foreground : Theme.muted)
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
      }
    }
    .padding(.vertical, 6)
    .sensoryFeedback(.selection, trigger: appearance)
  }
}

/// A tiny chat in fixed colors: a reply, your message, and the message field. System shows
/// light and dark split on the diagonal.
private struct ChatPreview: View {
  let option: Appearance

  var body: some View {
    switch option {
    case .light: Mock(dark: false)
    case .dark: Mock(dark: true)
    case .system:
      ZStack {
        Mock(dark: false)
        Mock(dark: true).mask(Diagonal())
      }
    }
  }

  private struct Mock: View {
    let dark: Bool

    var body: some View {
      let ink = dark ? Color(hex: 0xF5F5F5) : Color(hex: 0x262626)
      VStack(alignment: .leading, spacing: 5) {
        Capsule().fill(ink.opacity(0.55)).frame(width: 44, height: 4)
        Capsule().fill(ink.opacity(0.35)).frame(width: 34, height: 4)
        Capsule()
          .fill(ink.opacity(dark ? 0.16 : 0.08))
          .frame(width: 30, height: 10)
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.top, 2)
        Spacer(minLength: 0)
        Capsule()
          .fill(dark ? Color(hex: 0x1F1F1F) : .white)
          .overlay(Capsule().strokeBorder(ink.opacity(0.1)))
          .frame(height: 14)
          .overlay(alignment: .trailing) {
            Circle().fill(ink).frame(width: 8, height: 8).padding(.trailing, 3)
          }
      }
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(dark ? Color(hex: 0x0E0E0E) : Color(hex: 0xFCFCFC))
    }
  }

  /// The lower-right half of the tile.
  private nonisolated struct Diagonal: Shape {
    func path(in rect: CGRect) -> Path {
      Path { path in
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
      }
    }
  }
}
