// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ComicPress",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ComicPress",
            path: "Sources/ComicPress",
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreML"),
                .linkedFramework("Security"),
                .linkedFramework("Vision"),
            ]
        )
    ]
)
