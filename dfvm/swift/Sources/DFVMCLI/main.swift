// main.swift — CLI entry point for DFVM Swift interpreter
// Compile: swiftc -o dfvm DFVM.swift main.swift
// Usage:   ./dfvm program.dfvm

import Foundation
import DFVM

let args = CommandLine.arguments
if args.count < 2 {
    FileHandle.standardError.write("Usage: \(args[0]) program.dfvm\n".data(using: .utf8)!)
    exit(1)
}

let dfvm = DFVM()
do {
    try dfvm.loadFile(args[1])
    dfvm.run()
} catch {
    FileHandle.standardError.write("DFVM Error: \(error)\n".data(using: .utf8)!)
    exit(1)
}
