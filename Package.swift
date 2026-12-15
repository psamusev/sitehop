// swift-tools-version:5.9
// It lets SourceKit-LSP (the VS Code Swift extension) see that the files in src/SiteHop form one module, for
// completion, navigation and errors across files, and it builds the unit tests in tests/unit (npm run test:unit).
// The app itself is built by build.sh, which bundles it with its Info.plist, icon and Gluetun configuration.
import PackageDescription

let package = Package(
    name: "SiteHop",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SiteHop",
            path: "src/SiteHop",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        .testTarget(
            name: "SiteHopTests",
            dependencies: ["SiteHop"],
            path: "tests/unit",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
    ]
)
