// iOSExample.swift — Example of using DFVM in an iOS app
//
// This file is for documentation purposes only. In a real iOS app:
// 1. Add the DFVM Swift Package as a dependency
// 2. Load .dfvm files from the app bundle
// 3. Use DispatchQueue for background execution
// 4. Display output in a SwiftUI Text view

#if canImport(UIKit)
import UIKit

/// Example: Running a DFVM program in an iOS app
///
/// ```swift
/// import DFVM
///
/// class DFVMViewController: UIViewController {
///     let outputLabel = UILabel()
///
///     func runProgram() {
///         // Load .dfvm file from app bundle
///         guard let dfvmURL = Bundle.main.url(forResource: "program", withExtension: "dfvm"),
///               let data = try? Data(contentsOf: dfvmURL) else {
///             outputLabel.text = "Cannot load program.dfvm"
///             return
///         }
///
///         // Run on background thread
///         DispatchQueue.global(qos: .userInitiated).async {
///             let output = DFVM.run(data: data)
///
///             // Update UI on main thread
///             DispatchQueue.main.async {
///                 self.outputLabel.text = output
///             }
///         }
///     }
/// }
/// ```

/// Example: Using DFVM with a custom output handler
///
/// ```swift
/// let dfvm = DFVM()
/// dfvm.outputHandler = { text in
///     print(text, terminator: "")
/// }
/// try dfvm.loadFile("program.dfvm")
/// dfvm.run()
/// ```

#endif
