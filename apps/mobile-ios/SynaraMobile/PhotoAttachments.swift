import ImageIO
import PhotosUI
import SwiftUI

/// A photo picked for the next message, already shrunk and encoded for upload.
struct PendingPhoto: Identifiable, Equatable {
  let id = UUID()
  let jpeg: Data
  let thumbnail: UIImage

  /// Longest side sent to the Mac. Models scale larger images down anyway, and a full
  /// 12-megapixel photo would take a long time over Tailscale.
  nonisolated static let maxPixels = 2048

  /// Decodes, orients and shrinks a picked image off the main thread.
  @concurrent static func make(from data: Data) async -> PendingPhoto? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    else { return nil }
    let full = UIImage(cgImage: image)
    guard let jpeg = full.jpegData(compressionQuality: 0.82) else { return nil }
    let thumbnail = await full.byPreparingThumbnail(ofSize: CGSize(width: 192, height: 192)) ?? full
    return await PendingPhoto(jpeg: jpeg, thumbnail: thumbnail)
  }

  private init(jpeg: Data, thumbnail: UIImage) {
    self.jpeg = jpeg
    self.thumbnail = thumbnail
  }
}

/// The composer's "+": picks photos from the library for the next message.
struct PhotoButton: View {
  @Bindable var model: ThreadModel
  @State private var items: [PhotosPickerItem] = []

  private var room: Int { ThreadModel.maxPhotos - model.photos.count }

  var body: some View {
    PhotosPicker(
      selection: $items, maxSelectionCount: max(room, 1), selectionBehavior: .ordered, matching: .images,
      preferredItemEncoding: .current
    ) {
      Image(systemName: "plus")
        .font(.system(size: 18, weight: .regular))
        .foregroundStyle(Theme.foreground.opacity(0.92))
        .frame(width: 36, height: 36)
        .background(Theme.surfaceRaised, in: .circle)
    }
    .buttonStyle(PressableStyle(scale: 0.9))
    .disabled(room <= 0 || model.isSending)
    .accessibilityLabel("Add photos")
    .onChange(of: items) { _, picked in
      guard !picked.isEmpty else { return }
      items = []
      Task { await add(picked) }
    }
  }

  private func add(_ picked: [PhotosPickerItem]) async {
    var images: [Data?] = []
    for item in picked.prefix(room) { images.append(try? await item.loadTransferable(type: Data.self)) }
    await model.attachPhotos(images)
  }
}

/// Shows while the clipboard holds an image; a tap adds it to the next message. The system
/// paste button reads the clipboard without iOS asking "Allow Paste?" every time.
struct PasteImageButton: View {
  @Bindable var model: ThreadModel
  @State private var hasImage = UIPasteboard.general.hasImages

  var body: some View {
    ZStack {
      if hasImage && model.photos.count < ThreadModel.maxPhotos && !model.isSending {
        PasteButton(supportedContentTypes: [.image]) { providers in
          Task {
            var images: [Data?] = []
            for provider in providers { images.append(await provider.imageData()) }
            await model.attachPhotos(images)
          }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
        .tint(Theme.surfaceRaised)
        .foregroundStyle(Theme.foreground)
        .accessibilityLabel("Paste image")
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
      }
    }
    .animation(Theme.quick, value: hasImage)
    // Copying in another app doesn't notify this one, so check again on return too.
    .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in refresh() }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
      refresh()
    }
  }

  private func refresh() { hasImage = UIPasteboard.general.hasImages }
}

extension NSItemProvider {
  /// The image's original bytes (PNG, JPEG, HEIC…), or nil if it can't be read.
  func imageData() async -> Data? {
    await withCheckedContinuation { continuation in
      // Called on a background queue, so it must not inherit the main actor.
      _ = loadDataRepresentation(for: .image) { @Sendable data, _ in continuation.resume(returning: data) }
    }
  }
}

/// Thumbnails of the photos waiting to go, each with a remove button.
struct PhotoStrip: View {
  @Bindable var model: ThreadModel

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(model.photos) { photo in
          Image(uiImage: photo.thumbnail)
            .resizable()
            .scaledToFill()
            .frame(width: 64, height: 64)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border)
            }
            .overlay(alignment: .topTrailing) {
              Button {
                withAnimation(Theme.quick) { model.removePhoto(photo.id) }
              } label: {
                Image(systemName: "xmark")
                  .font(.system(size: 10, weight: .bold))
                  .foregroundStyle(.white)
                  .frame(width: 22, height: 22)
                  .background(.black.opacity(0.65), in: .circle)
                  .padding(4)
                  .contentShape(.rect)
              }
              .disabled(model.isSending)
              .accessibilityLabel("Remove photo")
            }
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, 12)
    }
    .scrollIndicators(.hidden)
    .scrollClipDisabled()
  }
}
