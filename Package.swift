// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "MailTM",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(
            name: "MailTM",
            targets: ["MailTM"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "MailTM",
            dependencies: [],
            path: "Sources/App"
        ),
        .testTarget(
            name: "AppTests",
            dependencies: ["MailTM"],
            path: "Tests/AppTests"
        )
    ]
)
