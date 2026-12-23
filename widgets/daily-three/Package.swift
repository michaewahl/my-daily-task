// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "DailyThree",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "daily-three-print", targets: ["DailyThreePrint"])],
    targets: [.executableTarget(name: "DailyThreePrint")]
)
