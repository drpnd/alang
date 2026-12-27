// swift-tools-version: 5.9
//
// AlangKit: the host of an alang program in an iOS app.  The program is an
// object file that dfvm-as writes (--object --target=ios, or
// --target=ios-simulator for the simulator); AlangKit has the functions of
// lib/ios.al, which it draws with SwiftUI, and calls the program.
// AlangCore, which AlangKit brings with it, is the part without a screen:
// an extension of the app (a notification service extension) links it
// alone, without SwiftUI's views.
//
// In an Xcode project: add this package, add the object file of the
// program to the app target ("Link Binary With Libraries", or
// OTHER_LDFLAGS), and start the program in the app.  The object file is
// for arm64 only: leave x86_64 out of the simulator's architectures
// (EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64).
//
//   import SwiftUI
//   import AlangKit
//
//   @main
//   struct MyApp: App {
//       init() { Alang.start() }
//       var body: some Scene { WindowGroup { AlangScreen() } }
//   }
//
// ios/alang-xcode.py writes such a project for programs of alang, and
// ios/alang-app.sh builds an app for the simulator without one.
import PackageDescription

let package = Package(
    name: "AlangKit",
    platforms: [.iOS("18.0")],
    products: [
        .library(name: "AlangKit", targets: ["AlangKit"]),
        .library(name: "AlangCore", targets: ["AlangCore"]),
    ],
    targets: [
        // the functions that the program of alang gives (alang.h)
        .target(name: "CAlang"),
        // the host without a screen: for an app and its extensions.  Its
        // privacy manifest says why it asks for the time since the start
        // (systemUptime, for timers) and keeps texts in UserDefaults
        // (ios_save, ios_load), as App Store Connect wants of an app.
        .target(name: "AlangCore", dependencies: ["CAlang"],
                resources: [.copy("PrivacyInfo.xcprivacy")]),
        // the screen, and what only an app has
        .target(name: "AlangKit", dependencies: ["AlangCore", "CAlang"]),
    ]
)
