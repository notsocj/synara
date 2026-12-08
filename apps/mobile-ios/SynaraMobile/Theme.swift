import SwiftUI

/// Synara's dark palette (apps/web/src/index.css, `.dark`), tuned for a phone.
enum Theme {
  /// `--background` in Synara dark.
  static let background = Color(red: 14 / 255, green: 14 / 255, blue: 14 / 255)
  /// The drawer sits one step above the chat so the edge between them reads.
  static let sidebar = Color(red: 8 / 255, green: 8 / 255, blue: 9 / 255)
  static let surface = Color.white.opacity(0.06)
  static let surfaceRaised = Color.white.opacity(0.09)
  /// Opaque, for things that float over scrolling text (composer, approval card).
  static let card = Color(red: 31 / 255, green: 31 / 255, blue: 31 / 255)
  static let selection = Color.white.opacity(0.08)
  static let border = Color.white.opacity(0.07)
  static let foreground = Color(white: 0.96)
  static let muted = Color(white: 0.58)
  static let faint = Color(white: 0.38)
  static let warning = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
  static let success = Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255)
  static let danger = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)
  static let link = Color(red: 0.55, green: 0.68, blue: 1)
  /// Code blocks sit a shade below the chat so they read as inset.
  static let codeBackground = Color(red: 22 / 255, green: 22 / 255, blue: 22 / 255)

  /// Motion. Drawer and sheets use a critically damped spring so a flick carries its speed;
  /// small state changes use a short ease-out.
  static let drawerSpring = Animation.spring(duration: 0.34, bounce: 0)
  static let quick = Animation.easeOut(duration: 0.18)
  static let enter = Animation.spring(duration: 0.3, bounce: 0)
}

/// A Solar icon (Iconify, linear set) from the asset catalog, tinted like text.
struct SolarIcon: View {
  let name: String
  var size: CGFloat = 22

  init(_ name: String, size: CGFloat = 22) {
    self.name = name
    self.size = size
  }

  var body: some View {
    Image("solar-\(name)")
      .renderingMode(.template)
      .resizable()
      .scaledToFit()
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// Frosted glass that fades out away from the edge, so content slides softly under a bar
/// (the native blur that expo-blur wraps).
struct EdgeBlur: View {
  var edge: VerticalEdge = .top

  var body: some View {
    let fade = LinearGradient(
      stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
      startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
    ZStack {
      Rectangle().fill(.ultraThinMaterial)
      // Dark glass: the blur hides shapes, the tint keeps white text from glowing through.
      Theme.background.opacity(0.9)
    }
    .mask(fade)
      .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
      .allowsHitTesting(false)
  }
}

/// Every tappable surface scales down a touch while pressed, so the app feels like it heard you.
struct PressableStyle: ButtonStyle {
  var scale: CGFloat = 0.97

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(.rect)
      .scaleEffect(configuration.isPressed ? scale : 1)
      .opacity(configuration.isPressed ? 0.85 : 1)
      .animation(.easeOut(duration: configuration.isPressed ? 0.1 : 0.16), value: configuration.isPressed)
  }
}

/// The round glass buttons in the top bar.
struct CircleButtonLabel<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    content
      .foregroundStyle(Theme.foreground)
      .frame(width: 44, height: 44)
      .background(Theme.surfaceRaised, in: .circle)
      .background(.ultraThinMaterial, in: .circle)
      .overlay(Circle().strokeBorder(Theme.border))
  }
}

/// Two lines, the lower one shorter: the drawer icon.
struct DrawerGlyph: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Capsule().frame(width: 18, height: 2)
      Capsule().frame(width: 11, height: 2)
    }
    .frame(width: 18, alignment: .leading)
  }
}

/// A small dot that breathes while an agent is working. Holds still with Reduce Motion on.
struct PulseDot: View {
  var color: Color = Theme.foreground
  var size: CGFloat = 8
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if reduceMotion {
      Circle().fill(color).frame(width: size, height: size)
    } else {
      Circle()
        .fill(color)
        .frame(width: size, height: size)
        .phaseAnimator([false, true]) { dot, expanded in
          dot.scaleEffect(expanded ? 1 : 0.7).opacity(expanded ? 1 : 0.45)
        } animation: { _ in .easeInOut(duration: 0.7) }
    }
  }
}
