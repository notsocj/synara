import SwiftUI

/// Synara's palette (apps/web/src/index.css, `:root` and `.dark`), tuned for a phone. Every
/// color has a light and a dark value and follows the appearance chosen in Settings.
enum Theme {
  /// `--background`.
  static let background = Color.adaptive(light: 0xFCFCFC, dark: 0x0E0E0E)
  /// The drawer sits one step off the chat so the edge between them reads.
  static let sidebar = Color.adaptive(light: 0xF3F3F3, dark: 0x080809)
  static let surface = Color.adaptive(light: .black.opacity(0.04), dark: .white.opacity(0.06))
  static let surfaceRaised = Color.adaptive(light: .black.opacity(0.06), dark: .white.opacity(0.09))
  /// Opaque, for things that float over scrolling text (composer, approval card).
  static let card = Color.adaptive(light: 0xFFFFFF, dark: 0x1F1F1F)
  static let selection = Color.adaptive(light: .black.opacity(0.05), dark: .white.opacity(0.08))
  static let border = Color.adaptive(light: .black.opacity(0.08), dark: .white.opacity(0.07))
  static let foreground = Color.adaptive(light: 0x262626, dark: 0xF5F5F5)
  /// Text and icons drawn on a `foreground` fill (the send button, a chosen pill).
  static let onForeground = Color.adaptive(light: 0xFFFFFF, dark: 0x000000)
  static let muted = Color.adaptive(light: 0x666666, dark: 0x949494)
  static let faint = Color.adaptive(light: 0xA3A3A3, dark: 0x616161)
  /// The lit top edge of floating surfaces.
  static let rim = Color.adaptive(light: .black, dark: .white)
  static let warning = Color.adaptive(light: 0xD97706, dark: 0xF59E0B)
  static let success = Color.adaptive(light: 0x059669, dark: 0x10B981)
  static let danger = Color.adaptive(light: 0xDC2626, dark: 0xF87171)
  static let link = Color.adaptive(light: 0x2563EB, dark: 0x8CADFF)
  /// Code blocks sit a shade off the chat so they read as inset.
  static let codeBackground = Color.adaptive(light: 0xF2F2F2, dark: 0x161616)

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
      // Tinted glass: the blur hides shapes, the tint keeps text from showing through.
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

extension Color {
  /// A color that follows the light or dark appearance. SwiftUI resolves it on its render
  /// thread too, so the provider must not be tied to the main actor.
  nonisolated static func adaptive(light: Color, dark: Color) -> Color {
    let light = UIColor(light), dark = UIColor(dark)
    return Color(UIColor { @Sendable traits in traits.userInterfaceStyle == .light ? light : dark })
  }

  static func adaptive(light: UInt32, dark: UInt32) -> Color {
    adaptive(light: Color(hex: light), dark: Color(hex: dark))
  }

  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
}

/// Light, dark, or whatever the iPhone is set to. Chosen in Settings, applied to the whole app.
enum Appearance: String, CaseIterable, Identifiable {
  case system, light, dark

  static let storageKey = "appearance"
  /// Synara has always been dark; that stays the default.
  static let fallback = Appearance.dark

  var id: String { rawValue }
  var title: String {
    switch self {
    case .system: "System"
    case .light: "Light"
    case .dark: "Dark"
    }
  }

  private var style: UIUserInterfaceStyle {
    switch self {
    case .system: .unspecified
    case .light: .light
    case .dark: .dark
    }
  }

  /// A short crossfade on change, so the whole app doesn't flash from one palette to the other.
  static func apply(_ appearance: Appearance, animated: Bool) {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    for window in windows {
      let change = { window.overrideUserInterfaceStyle = appearance.style }
      if animated, !UIAccessibility.isReduceMotionEnabled {
        UIView.transition(with: window, duration: 0.25, options: .transitionCrossDissolve, animations: change)
      } else {
        change()
      }
    }
  }
}
