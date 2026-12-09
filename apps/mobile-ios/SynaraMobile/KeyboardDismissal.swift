import UIKit

/// Any tap outside a text field puts the keyboard away. The tap still reaches whatever is under
/// the finger, so buttons and links keep working.
final class KeyboardDismissal: NSObject, UIGestureRecognizerDelegate {
  private static let shared = KeyboardDismissal()
  private static var installed = Set<ObjectIdentifier>()

  /// Adds the tap to every window of the app, once each.
  static func install() {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    for window in windows where installed.insert(ObjectIdentifier(window)).inserted {
      let tap = UITapGestureRecognizer(target: shared, action: #selector(dismiss(_:)))
      tap.cancelsTouchesInView = false
      tap.delegate = shared
      window.addGestureRecognizer(tap)
    }
  }

  @objc private func dismiss(_ tap: UITapGestureRecognizer) {
    tap.view?.endEditing(true)
  }

  /// A tap inside a text field or text view places the cursor instead.
  func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    var view = touch.view
    while let current = view {
      if current is UITextView || current is UITextField { return false }
      view = current.superview
    }
    return true
  }

  func gestureRecognizer(
    _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool {
    true
  }
}
