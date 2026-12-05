// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "entoli_integrations",
  platforms: [
    .iOS("26.0"),
    .macOS("15.0"),
  ],
  products: [
    .library(name: "entoli-integrations", targets: ["entoli_integrations"])
  ],
  dependencies: [],
  targets: [
    .target(name: "entoli_integrations", dependencies: [])
  ]
)
