// DFVMTests.swift — Unit tests for the DFVM Swift interpreter
// Run: swift test

import XCTest
@testable import DFVM

final class DFVMTests: XCTestCase {

    /// Helper: compile .al to .dfvm using the alang compiler, then run with Swift DFVM
    private func compileAndRun(_ alSource: String) -> String {
        let tmpDir = NSTemporaryDirectory()
        let alPath = tmpDir + "test_\(UUID().uuidString).al"
        let dfvmPath = tmpDir + "test_\(UUID().uuidString).dfvm"

        // Write .al source
        try? alSource.write(toFile: alPath, atomically: true, encoding: .utf8)

        // Compile with alang
        let task = Process()
        task.launchPath = "/tmp/parser_test"
        task.arguments = [alPath, dfvmPath, "--dfvm"]
        task.launch()
        task.waitUntilExit()

        guard task.terminationStatus == 0 else {
            return "COMPILE FAILED"
        }

        // Run with Swift DFVM
        return DFVM.runFile(dfvmPath)
    }

    func testPrintln42() {
        let output = compileAndRun("fn main() { println(42) }")
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines), "42")
    }

    func testAdd() {
        let output = compileAndRun("""
            fn add(a: i64, b: i64) (r: i64) { mut r = a + b }
            fn main() { let x = add(3, 4); println(x) }
            """)
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines), "7")
    }

    func testFibonacci() {
        let output = compileAndRun("""
            fn fib(n: i64) (r: i64) {
                if n < 2 { mut r = n }
                else {
                    let a = fib(n - 1)
                    let b = fib(n - 2)
                    mut r = a + b
                }
            }
            fn main() { println(fib(10)) }
            """)
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines), "55")
    }

    func testWhileLoop() {
        let output = compileAndRun("""
            fn main() {
                let i = 0
                while i < 5 { println(i); let i = i + 1 }
            }
            """)
        let lines = output.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines, ["0", "1", "2", "3", "4"])
    }

    func testGlobals() {
        let output = compileAndRun("""
            let g_count: i64 = 0
            fn increment() (r: i64) { mut g_count = g_count + 1; mut r = g_count }
            fn main() { println(increment()); println(increment()); println(increment()) }
            """)
        let lines = output.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines, ["1", "2", "3"])
    }

    func testArithmetic() {
        let output = compileAndRun("""
            fn main() {
                println(10 + 20)
                println(100 - 30)
                println(6 * 7)
                println(84 / 4)
                println(17 % 5)
            }
            """)
        let lines = output.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines, ["30", "70", "42", "21", "2"])
    }

    func testIfElse() {
        let output = compileAndRun("""
            fn abs_val(x: i64) (r: i64) {
                if x < 0 { mut r = 0 - x }
                else { mut r = x }
            }
            fn main() { println(abs_val(7)); println(abs_val(0 - 3)) }
            """)
        let lines = output.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines, ["7", "3"])
    }
}
