// swift-tools-version:6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Nearby",
	 platforms: [
			  .macOS(.v14),
			  .iOS(.v17),
			  .watchOS(.v10)
		 ],
    products: [
        .library(
            name: "Nearby",
            targets: ["Nearby"]),
        .library(
            name: "NearbySwiftUI",
            targets: ["NearbySwiftUI"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "NearbyCore"),
        .target(
            name: "Nearby",
            dependencies: ["NearbyCore"],
            path: "Sources/NearbyMultipeer"),
        .target(
            name: "NearbySwiftUI",
            dependencies: ["Nearby"],
            path: "Sources/NearbySwiftUI"),
        .testTarget(
            name: "NearbyTests",
            dependencies: ["Nearby"],
            path: "Tests/NearbyTests"),
        .testTarget(
            name: "NearbySwiftUITests",
            dependencies: ["NearbySwiftUI"],
            path: "Tests/NearbySwiftUITests"),
    ]
)
