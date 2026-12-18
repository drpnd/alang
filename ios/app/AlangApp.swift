// The app around a program of alang, for any program of lib/ios.al:
// SwiftUI shows the screen that the program builds (AlangScreen), and
// Alang.start() runs its main once.  ios/alang-app.sh and the Xcode
// project of examples/ios use it; an app with more to do in Swift writes
// its own.

import SwiftUI

#if canImport(AlangKit)
import AlangKit
#endif

@main
struct AlangApp: App {
    init() {
        Alang.start()
    }

    var body: some Scene {
        WindowGroup {
            AlangScreen()
        }
    }
}
