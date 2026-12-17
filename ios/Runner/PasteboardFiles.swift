import Flutter
import UIKit
import UniformTypeIdentifiers

/// What a paste brings that is not text, ranked as the other runners rank it:
/// a file over its name as text, and text over a picture of itself. See
/// "Attachments" in packages/entoli_core/lib/model/AGENTS.md.
struct PasteboardFiles {
  private let pasteboard: UIPasteboard
  private let files: [PastedFile]

  /// Looks at types and names alone, which raises no paste prompt.
  init(_ pasteboard: UIPasteboard) {
    self.pasteboard = pasteboard
    let found = pasteboard.itemProviders.enumerated().compactMap(PastedFile.init)
    let named = found.filter(\.isNamed)
    files = !named.isEmpty ? named : pasteboard.hasStrings ? [] : found
  }

  var isEmpty: Bool { files.isEmpty }

  /// The name and bytes of each, as `ChannelClipboardFiles` reads them. Not
  /// through the item providers, whose loads iOS refuses where this asks the
  /// user.
  func read() -> [[String: Any]] {
    files.compactMap { $0.read(from: pasteboard) }
  }
}

/// One item of the pasteboard that has content other than a link.
private struct PastedFile {
  /// The pictures the models read; a photo's HEIC is made a JPEG.
  private static let readable: [UTType] = [.png, .jpeg, .gif, .webP]

  private let index: Int
  private let type: UTType
  private let name: String?
  private let isOnDisk: Bool

  var isNamed: Bool { isOnDisk || name != nil }

  init?(index: Int, provider: NSItemProvider) {
    let types = provider.registeredContentTypes.filter {
      $0.conforms(to: .data) && !$0.conforms(to: .url)
    }
    guard let type = types.first(where: Self.readable.contains) ?? types.first else { return nil }
    self.index = index
    self.type = type
    name = provider.suggestedName
    isOnDisk = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
  }

  func read(from pasteboard: UIPasteboard) -> [String: Any]? {
    guard var bytes = data(type, from: pasteboard) else {
      NSLog("[clipboard] a pasted %@ was not read", type.identifier)
      return nil
    }
    var type = type
    if type.conforms(to: .image), !Self.readable.contains(type),
      let jpeg = UIImage(data: bytes)?.jpegData(compressionQuality: 0.9)
    {
      (bytes, type) = (jpeg, .jpeg)
    }
    var file: [String: Any] = ["bytes": FlutterStandardTypedData(bytes: bytes)]
    file["name"] = filename(type, from: pasteboard)
    return file
  }

  private func filename(_ type: UTType, from pasteboard: UIPasteboard) -> String? {
    let path = isOnDisk
      ? data(.fileURL, from: pasteboard).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
      : nil
    guard let name = path?.lastPathComponent ?? name else { return nil }
    let url = URL(fileURLWithPath: name)
    // A converted photo's name says what it was.
    if type == .jpeg, UTType(filenameExtension: url.pathExtension) != .jpeg {
      return url.deletingPathExtension().appendingPathExtension(for: type).lastPathComponent
    }
    return url.pathExtension.isEmpty
      ? url.appendingPathExtension(for: type).lastPathComponent : url.lastPathComponent
  }

  private func data(_ type: UTType, from pasteboard: UIPasteboard) -> Data? {
    pasteboard.data(forPasteboardType: type.identifier, inItemSet: IndexSet(integer: index))?.first
  }
}
