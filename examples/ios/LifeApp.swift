// The app around life.al: SwiftUI shows the screen that the program of
// alang builds (AlangScreen), and Alang.start() runs its main once.
//
// build.sh compiles this file together with the sources of
// ios/AlangKit; an app in Xcode adds the package instead, and then
// AlangKit is a module of its own.

import SwiftUI

#if canImport(AlangKit)
import AlangKit
#endif

@main
struct LifeApp: App {
    init() {
        Alang.start()
    }

    var body: some Scene {
        WindowGroup {
            AlangScreen()
                .preferredColorScheme(.dark)
        }
    }
}
