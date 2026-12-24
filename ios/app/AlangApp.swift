// The app around a program of alang, for any program of lib/ios.al:
// SwiftUI shows the screen that the program builds (AlangScreen), and
// Alang.start() runs its main once, also when the system starts the app
// in the background, with no screen.  AlangAppDelegate passes remote
// notifications and the device token on to the program.
// ios/alang-app.sh and the Xcode project of examples/ios use it; an app
// with more to do in Swift writes its own.

import SwiftUI

#if canImport(AlangKit)
import AlangKit
#endif

@main
struct AlangApp: App {
    @UIApplicationDelegateAdaptor(AlangAppDelegate.self) var delegate

    init() {
        Alang.start()
    }

    var body: some Scene {
        WindowGroup {
            AlangScreen()
        }
    }
}
