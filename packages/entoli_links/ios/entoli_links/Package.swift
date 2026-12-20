// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "entoli_links",
  platforms: [
    .iOS("26.0")
  ],
  products: [
    .library(name: "entoli-links", targets: ["entoli_links"])
  ],
  dependencies: [],
  targets: [
    .target(name: "entoli_links", dependencies: [])
  ]
)
