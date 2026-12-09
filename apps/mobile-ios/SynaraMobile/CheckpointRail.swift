import SwiftUI

/// One message the user sent: a stop on the rail.
struct Checkpoint: Identifiable, Equatable {
  /// The chat item to scroll to.
  let id: String
  /// Its position among the chat's items.
  let index: Int
  let text: String
  /// The start of the turn's last reply, the muted second line of the preview.
  let reply: String
  let photoCount: Int

  static func make(from items: [ChatItem]) -> [Checkpoint] {
    var checkpoints: [Checkpoint] = []
    var reply = ""
    for (index, item) in items.enumerated() {
      guard case .message(_, let message, let text) = item else { continue }
      if message.role == "user" {
        if var last = checkpoints.popLast() {
          last = Checkpoint(id: last.id, index: last.index, text: last.text, reply: reply, photoCount: last.photoCount)
          checkpoints.append(last)
        }
        reply = ""
        checkpoints.append(
          Checkpoint(id: item.id, index: index, text: preview(text), reply: "",
                     photoCount: message.attachments?.count ?? 0))
      } else if message.role == "assistant", !text.isEmpty {
        reply = preview(text)
      }
    }
    if var last = checkpoints.popLast() {
      last = Checkpoint(id: last.id, index: last.index, text: last.text, reply: reply, photoCount: last.photoCount)
      checkpoints.append(last)
    }
    return checkpoints
  }

  private static func preview(_ text: String) -> String {
    let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return words.count > 240 ? String(words.prefix(240)) + "…" : words
  }
}

/// The right-edge stack of ticks, one per sent message, like the desktop's message trail.
/// Touch and hold to scrub: the ticks near the finger grow like the macOS Dock, the chat jumps
/// to each message as the finger passes it, and every new stop ticks the Taptic Engine.
struct CheckpointRail: View {
  let checkpoints: [Checkpoint]
  /// The message the reader is in.
  let anchorId: String?
  /// Messages with part of their turn on screen.
  let visibleIds: Set<String>
  let onScrub: (Checkpoint) -> Void

  @State private var fingerY: CGFloat?
  @State private var focused: Int?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let maxHeight: CGFloat
  private let tickHeight: CGFloat = 2.5
  private let trailingInset: CGFloat = 5
  private let restWidth: CGFloat = 5
  private let expandedWidth: CGFloat = 12
  private let magnifiedWidth: CGFloat = 40
  /// Ticks closer than this blur into a bar, so long chats show a sample of their stops.
  private let minSpacing: CGFloat = 6
  private let idealSpacing: CGFloat = 13
  private let verticalPad: CGFloat = 20

  init(
    checkpoints: [Checkpoint], anchorId: String?, visibleIds: Set<String>, maxHeight: CGFloat,
    onScrub: @escaping (Checkpoint) -> Void
  ) {
    self.checkpoints = checkpoints
    self.anchorId = anchorId
    self.visibleIds = visibleIds
    self.maxHeight = maxHeight
    self.onScrub = onScrub
  }

  private var isHolding: Bool { fingerY != nil }

  /// The checkpoints that get a tick: all of them, or an even sample when they don't fit.
  private var ticks: [Int] {
    let fit = Int(maxHeight / minSpacing) + 1
    guard checkpoints.count > fit, fit > 1 else { return Array(checkpoints.indices) }
    let last = checkpoints.count - 1
    return (0..<fit).map { Int((Double($0) * Double(last) / Double(fit - 1)).rounded()) }
  }

  private func spacing(_ count: Int) -> CGFloat {
    count > 1 ? min(idealSpacing, maxHeight / CGFloat(count - 1)) : 0
  }

  var body: some View {
    let ticks = self.ticks
    let spacing = spacing(ticks.count)
    let height = spacing * CGFloat(max(ticks.count - 1, 0))
    let anchorTick = anchorId.flatMap { id in ticks.lastIndex { checkpoints[$0].id == id } }

    ZStack(alignment: .topTrailing) {
      // A soft plate behind the ticks while holding, so they read over the chat.
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .fill(.ultraThinMaterial)
        .frame(width: magnifiedWidth + 20, height: height + 28)
        .padding(.top, verticalPad - 14)
        .padding(.trailing, max(trailingInset - 8, 0))
        .opacity(isHolding ? 1 : 0)
        .scaleEffect(isHolding || reduceMotion ? 1 : 0.96, anchor: .trailing)

      ForEach(Array(ticks.enumerated()), id: \.offset) { position, checkpoint in
        let y = CGFloat(position) * spacing
        Capsule()
          .fill(Theme.foreground)
          .frame(width: width(position, checkpoint: checkpoint, y: y, spacing: spacing, anchor: anchorTick), height: tickHeight)
          .opacity(opacity(position, checkpoint: checkpoint, anchor: anchorTick))
          .offset(x: -trailingInset, y: verticalPad + y - tickHeight / 2)
      }

      if let focused, isHolding {
        PreviewCard(checkpoint: checkpoints[ticks[focused]], number: ticks[focused] + 1, total: checkpoints.count)
          .frame(width: 236)
          // The rail's own frame is short; the card takes the height its two lines need.
          .fixedSize(horizontal: false, vertical: true)
          .alignmentGuide(.top) { $0[VerticalAlignment.center] - (verticalPad + CGFloat(focused) * spacing) }
          .offset(x: -(trailingInset + magnifiedWidth + 14))
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
          .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0), value: focused)
      }
    }
    .frame(width: 44, height: height + verticalPad * 2, alignment: .topTrailing)
    .contentShape(Rectangle())
    .gesture(scrub(ticks: ticks, spacing: spacing, height: height))
    // Widths follow the finger directly; settling back after release is the only easing.
    .animation(isHolding ? .interactiveSpring(duration: 0.16) : Theme.enter, value: fingerY)
    .animation(Theme.quick, value: isHolding)
    .animation(Theme.quick, value: anchorId)
    .sensoryFeedback(trigger: focused) { old, new in
      switch (old, new) {
      case (nil, .some): .impact(weight: .light, intensity: 0.8)
      case (.some, .some): .selection
      default: nil
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Your messages")
    .accessibilityValue(anchorTick.map { "Message \(ticks[$0] + 1) of \(checkpoints.count)" } ?? "")
    .accessibilityAdjustableAction { direction in
      let current = anchorId.flatMap { id in checkpoints.firstIndex { $0.id == id } } ?? checkpoints.count - 1
      let next = direction == .increment ? min(current + 1, checkpoints.count - 1) : max(current - 1, 0)
      onScrub(checkpoints[next])
    }
  }

  private func scrub(ticks: [Int], spacing: CGFloat, height: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        // A little past either end still holds the end tick, with the plate as the edge.
        let y = min(max(value.location.y - verticalPad, -spacing), height + spacing)
        fingerY = y
        let tick = spacing > 0 ? Int((min(max(y, 0), height) / spacing).rounded()) : 0
        if tick != focused {
          focused = tick
          onScrub(checkpoints[ticks[tick]])
        }
      }
      .onEnded { _ in
        fingerY = nil
        focused = nil
      }
  }

  /// Short at rest; while holding, a Gaussian bump centred on the finger, like the Dock.
  private func width(_ position: Int, checkpoint: Int, y: CGFloat, spacing: CGFloat, anchor: Int?) -> CGFloat {
    guard let fingerY else {
      // At rest the rail stays inside the chat's margin.
      if position == anchor { return restWidth + 6 }
      return visibleIds.contains(checkpoints[checkpoint].id) ? restWidth + 3 : restWidth
    }
    let distance = (y - fingerY) / max(spacing, 1)
    let sigma: CGFloat = 1.4
    let weight = exp(-(distance * distance) / (2 * sigma * sigma))
    return expandedWidth + (magnifiedWidth - expandedWidth) * weight
  }

  private func opacity(_ position: Int, checkpoint: Int, anchor: Int?) -> Double {
    if isHolding { return position == focused ? 1 : 0.4 }
    if position == anchor { return 0.9 }
    return visibleIds.contains(checkpoints[checkpoint].id) ? 0.5 : 0.22
  }
}

/// What the finger is on: the message, and the start of the reply it got.
private struct PreviewCard: View {
  let checkpoint: Checkpoint
  let number: Int
  let total: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text("\(number) of \(total)")
        if checkpoint.photoCount > 0 {
          Image(systemName: "photo")
          if checkpoint.photoCount > 1 { Text("\(checkpoint.photoCount)") }
        }
      }
      .font(.system(size: 12, weight: .medium).monospacedDigit())
      .foregroundStyle(Theme.faint)
      Text(checkpoint.text.isEmpty ? "Photo" : checkpoint.text)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Theme.foreground)
        .lineLimit(2)
      if !checkpoint.reply.isEmpty {
        Text(checkpoint.reply)
          .font(.system(size: 13))
          .foregroundStyle(Theme.muted)
          .lineLimit(2)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border))
    .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    .allowsHitTesting(false)
  }
}
