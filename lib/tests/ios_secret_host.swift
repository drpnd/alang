// A host of ios_secret_ext.al for the simulator (xcrun simctl spawn),
// linked as an extension is, with AlangCore alone: it runs the program,
// whose main prints and ends the process.

import Foundation

@main
struct SecretHost {
    static func main() {
        Alang.start()
    }
}
