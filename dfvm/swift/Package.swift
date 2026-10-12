// swift-tools-version: 5.9
// Package.swift for DFVM Swift Package

import PackageDescription

let package = Package(
    name: "DFVM",
    platforms: [
        .macOS(.v12),
        .iOS(.v15)
    ],
    products: [
        .library(name: "DFVM", targets: ["DFVM"]),
        .executable(name: "dfvm-cli", targets: ["DFVMCLI"]),
    ],
    targets: [
        .target(
            name: "DFVM",
            path: "Sources/DFVM"
        ),
        .executableTarget(
            name: "DFVMCLI",
            dependencies: ["DFVM"],
            path: "Sources/DFVMCLI"
        ),
        .testTarget(
            name: "DFVMTests",
            dependencies: ["DFVM"],
            path: "Tests/DFVMTests"
        ),
    ]
)
