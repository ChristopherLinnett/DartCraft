// swift-tools-version: 6.0

import PackageDescription

// Flutter reads a plugin's manifest at this fixed place and copies the package beside the app's own during the
// build, where `../FlutterFramework` is the framework copy Flutter puts there; in the checkout the path stands
// for nothing until then, which is why the manifest can name no parent of its own.
let package = Package(
    name: "app_trip",
    platforms: [.iOS("17.0")],
    products: [.library(name: "app-trip", targets: ["app_trip"])],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "app_trip",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
