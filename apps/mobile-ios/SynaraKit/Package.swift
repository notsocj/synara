// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "SynaraKit",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [.library(name: "SynaraKit", targets: ["SynaraKit"])],
  targets: [
    .target(name: "SynaraKit"),
    .testTarget(name: "SynaraKitTests", dependencies: ["SynaraKit"]),
  ]
)
