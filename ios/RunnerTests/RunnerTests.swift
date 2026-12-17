import Flutter
import UIKit
import XCTest

@testable import Runner

final class PasteTests: XCTestCase {
  func testAPasteIsFilesOverTextOverPictures() {
    let pasteboard = UIPasteboard.withUniqueName()
    defer { UIPasteboard.remove(withName: pasteboard.name) }
    let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in }

    pasteboard.items = [["public.utf8-plain-text": "cells", "public.png": png]]
    XCTAssertTrue(PasteboardFiles(pasteboard).isEmpty)

    pasteboard.items = [["public.png": png]]
    let picture = PasteboardFiles(pasteboard).read()
    XCTAssertEqual(picture.map { ($0["bytes"] as? FlutterStandardTypedData)?.data }, [png])

    pasteboard.items = [
      [
        "public.plain-text": Data("hi".utf8),
        "public.file-url": URL(fileURLWithPath: "/a/notes.txt").dataRepresentation,
      ]
    ]
    let files = PasteboardFiles(pasteboard).read()
    XCTAssertEqual(files.map { $0["name"] as? String }, ["notes.txt"])
  }
}
