// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "entoli_cloud",
  platforms: [
    .iOS("26.0"),
    .macOS("15.0"),
  ],
  products: [
    .library(name: "entoli-cloud", targets: ["entoli_cloud"])
  ],
  dependencies: [],
  targets: [
    .target(name: "entoli_cloud", dependencies: [])
  ]
)
