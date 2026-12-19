// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "VoicePilot",
  platforms: [.macOS("26.0")],
  targets: [
    .executableTarget(
      name: "VoicePilot",
      path: "Sources/VoicePilot",
      swiftSettings: [.swiftLanguageMode(.v5)],
      linkerSettings: [.linkedFramework("Carbon")]
    )
  ]
)
