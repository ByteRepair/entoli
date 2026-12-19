// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "entoli_cephalon",
  platforms: [
    .macOS("15.0")
  ],
  products: [
    .library(name: "entoli-cephalon", targets: ["entoli_cephalon"])
  ],
  dependencies: [],
  targets: [
    .target(name: "entoli_cephalon", dependencies: [])
  ]
)
