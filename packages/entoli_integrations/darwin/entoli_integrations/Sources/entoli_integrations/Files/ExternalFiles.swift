#if os(iOS)
  import UIKit
  import UniformTypeIdentifiers

  /// External Files on iOS: folders picked with the document picker, kept
  /// as bookmarks, which carry their security scope with them. Every read
  /// and write is coordinated, which is what has a file provider download a
  /// file that is only a placeholder on the device, and runs off the main
  /// thread.
  final class ExternalFiles: NSObject, ExternalFilesApi, UIDocumentPickerDelegate {
    private var picking: ((Result<PickedFolderMessage?, Error>) -> Void)?
    private let queue = DispatchQueue(label: "io.byterepair.entoli.files", qos: .userInitiated)

    func pick(completion: @escaping (Result<PickedFolderMessage?, Error>) -> Void) {
      guard picking == nil else { return completion(.failure(fault("busy"))) }
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
      picker.delegate = self
      guard ComposeSheet.present(picker, delegate: self) else {
        return completion(.failure(fault("no-screen")))
      }
      picking = completion
    }

    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
      finish(picker) {
        guard let url = urls.first else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
        return PickedFolderMessage(
          name: name ?? url.lastPathComponent,
          ref: try url.bookmarkData().base64EncodedString()
        )
      }
    }

    func documentPickerWasCancelled(_ picker: UIDocumentPickerViewController) {
      finish(picker) { nil }
    }

    private func finish(
      _ picker: UIDocumentPickerViewController,
      _ answer: () throws -> PickedFolderMessage?
    ) {
      ComposeSheet.finished(self, picker)
      let completion = picking
      picking = nil
      completion?(Result { try answer() })
    }

    func opens(ref: String, completion: @escaping (Result<Bool, Error>) -> Void) {
      run(completion) {
        (try? self.inFolder(ref, []) { FileManager.default.fileExists(atPath: $0.path) }) ?? false
      }
    }

    func list(
      ref: String, path: [String],
      completion: @escaping (Result<[ExternalEntryMessage], Error>) -> Void
    ) {
      run(completion) {
        try self.inFolder(ref, path) { url in
          try self.coordinated(reading: url) { url in
            guard try url.isDirectory else { throw self.fault("not-folder") }
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            return try FileManager.default
              .contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
              .compactMap(self.entry)
          }
        }
      }
    }

    func copyOut(
      ref: String, path: [String], localPath: String,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      run(completion) {
        try self.inFolder(ref, path) { url in
          try self.coordinated(reading: url) { url in
            guard !(try url.isDirectory) else { throw self.fault("is-folder") }
            try self.replace(URL(fileURLWithPath: localPath), with: url)
          }
        }
      }
    }

    func copyIn(
      localPath: String, ref: String, path: [String],
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      run(completion) {
        try self.inFolder(ref, path) { url in
          try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
          try self.coordinated(writing: url) { url in
            if (try? url.isDirectory) == true { throw self.fault("is-folder") }
            try self.replace(url, with: URL(fileURLWithPath: localPath))
          }
        }
      }
    }

    /// [work] on [path] inside the folder [ref] names, while its security
    /// scope is open.
    private func inFolder<T>(_ ref: String, _ path: [String], _ work: (URL) throws -> T) throws -> T {
      var stale = false
      guard let bookmark = Data(base64Encoded: ref),
        let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
        root.startAccessingSecurityScopedResource()
      else { throw fault("unreachable") }
      defer { root.stopAccessingSecurityScopedResource() }
      return try work(path.reduce(root) { $0.appendingPathComponent($1) })
    }

    private func coordinated<T>(reading url: URL, _ work: (URL) throws -> T) throws -> T {
      try coordinate(
        { coordinator, error, body in
          coordinator.coordinate(readingItemAt: url, options: [], error: error, byAccessor: body)
        }, work)
    }

    private func coordinated<T>(writing url: URL, _ work: (URL) throws -> T) throws -> T {
      try coordinate(
        { coordinator, error, body in
          coordinator.coordinate(
            writingItemAt: url, options: .forReplacing, error: error, byAccessor: body)
        }, work)
    }

    /// Runs [work] inside the coordination [start] asks for. A file that is
    /// missing is said as `not-found`, whichever step found it missing.
    private func coordinate<T>(
      _ start: (NSFileCoordinator, NSErrorPointer, (URL) -> Void) -> Void,
      _ work: (URL) throws -> T
    ) throws -> T {
      var refused: NSError?
      var answer: Result<T, Error>?
      start(NSFileCoordinator(), &refused) { url in answer = Result { try work(url) } }
      do {
        if let refused { throw refused }
        return try answer!.get()
      } catch let error as NSError
        where error.domain == NSCocoaErrorDomain
        && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
      {
        throw fault("not-found")
      }
    }

    private func replace(_ destination: URL, with source: URL) throws {
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.copyItem(at: source, to: destination)
    }

    /// What [url] is, as the agent is told. A file iCloud has not
    /// downloaded is listed as `.name.icloud`, and named here as itself;
    /// any other hidden file is left out.
    private func entry(_ url: URL) -> ExternalEntryMessage? {
      var name = url.lastPathComponent
      let placeholder = name.hasPrefix(".") && name.hasSuffix(".icloud")
      if placeholder {
        name = String(name.dropFirst().dropLast(".icloud".count))
      } else if name.hasPrefix(".") {
        return nil
      }
      let values = try? url.resourceValues(forKeys: [
        .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
      ])
      let directory = values?.isDirectory ?? false
      return ExternalEntryMessage(
        name: name,
        directory: directory,
        size: directory || placeholder ? nil : values?.fileSize.map(Int64.init),
        modifiedMs: values?.contentModificationDate.map { Int64($0.timeIntervalSince1970 * 1000) }
      )
    }

    private func run<T>(_ completion: @escaping (Result<T, Error>) -> Void, _ work: @escaping () throws -> T) {
      queue.async {
        let answer = Result { try work() }
        DispatchQueue.main.async { completion(answer) }
      }
    }

    private func fault(_ code: String) -> ExternalFilesError {
      ExternalFilesError(code: code, message: nil, details: nil)
    }
  }

  extension URL {
    fileprivate var isDirectory: Bool {
      get throws { try resourceValues(forKeys: [.isDirectoryKey]).isDirectory ?? false }
    }
  }
#endif
