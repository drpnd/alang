// DFVM.swift — Data Flow Virtual Machine interpreter (Swift implementation)
//
// Portable Swift implementation of the DFVM bytecode interpreter.
// Runs on iOS, macOS, and Linux via Swift.
//
// Usage:
//   let dfvm = DFVM()
//   try dfvm.loadFile("program.dfvm")
//   dfvm.run()
//
// Or from data:
//   let dfvm = DFVM()
//   try dfvm.load(data: fileData)
//   dfvm.run()

import Foundation

// MARK: - DFVM Opcodes

private enum Opcode: UInt8 {
    case constI64   = 1
    case constStr   = 3
    case constNull  = 4
    case add    = 16
    case sub    = 17
    case mul    = 18
    case div    = 19
    case rem    = 20
    case neg    = 25
    case eq     = 32
    case ne     = 33
    case lt     = 34
    case le     = 35
    case gt     = 36
    case ge     = 37
    case and    = 48
    case or     = 49
    case xor    = 50
    case not    = 51
    case shl    = 52
    case shr    = 53
    case loadLocal  = 64
    case storeLocal  = 65
    case loadGlobal = 66
    case storeGlobal = 67
    case pop    = 68
    case br       = 80
    case brTrue  = 81
    case brFalse = 82
    case ret      = 84
    case call     = 96
    case callBuiltin = 97
    case halt     = 255
}

// MARK: - DFVM Errors

public enum DFVMError: Error {
    case fileNotFound(String)
    case invalidFormat
    case unknownOpcode(UInt8, Int)
    case stackUnderflow
    case callStackOverflow
}

// MARK: - DFVM State

/// Call frame for the call stack
private struct CallFrame {
    var returnPC: Int64
    var returnSP: Int64
    var returnLocals: [Int64]
}

/// DFVM interpreter — runs .dfvm bytecode on iOS/macOS/Linux
public final class DFVM {

    // Bytecode (past the 24-byte header)
    private var bytecode: [UInt8] = []
    private var pc: Int = 0

    // Operand stack
    private var stack: [Int64] = []
    private var sp: Int = 0

    // Call stack
    private var callStack: [CallFrame] = []

    // Locals for the current function
    private var locals: [Int64] = Array(repeating: 0, count: 512)

    // Global variables
    private var globals: [Int64] = Array(repeating: 0, count: 65536)

    // Running flag
    private var running = false

    // String table (loaded from .dfvm file)
    private var strTable: [UInt8] = []

    // Output handler (customizable for iOS)
    public var outputHandler: ((String) -> Void)?

    // MARK: - Initialization

    public init() {}

    // MARK: - Loading

    /// Load DFVM bytecode from raw data (including the 24-byte header)
    public func load(data: Data) throws {
        guard data.count >= 24 else { throw DFVMError.invalidFormat }

        // Validate magic "DFVM"
        let magic = String(data: data.subdata(in: 0..<4), encoding: .ascii)
        guard magic == "DFVM" else { throw DFVMError.invalidFormat }

        // Read header size (bytes 8-15 as u64)
        var headerSize: UInt64 = 24
        data.withUnsafeBytes { ptr in
            let rawPtr = ptr.baseAddress!.advanced(by: 8)
            headerSize = rawPtr.assumingMemoryBound(to: UInt64.self).pointee
        }
        let hs = Int(headerSize < 24 ? 24 : headerSize)

        // Extract bytecode (past header)
        // Read string table offset from header (bytes 16-23)
        var strOff: UInt64 = 0
        data.withUnsafeBytes { ptr in
            strOff = ptr.baseAddress!.advanced(by: 16).assumingMemoryBound(to: UInt64.self).pointee
        }
        let strOffInt = Int(strOff)
        if strOffInt > hs && strOffInt < data.count {
            bytecode = Array(data[hs..<strOffInt])
            strTable = Array(data[strOffInt..<data.count])
        } else {
            bytecode = Array(data[hs..<data.count])
            strTable = []
        }
    }

    /// Load DFVM bytecode from a file
    public func loadFile(_ path: String) throws {
        let url = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: url)
        try load(data: data)
    }

    // MARK: - Execution

    /// Run the DFVM interpreter
    public func run() {
        pc = 0
        sp = 0
        stack = Array(repeating: 0, count: 65536)
        locals = Array(repeating: 0, count: 512)
        globals = Array(repeating: 0, count: 65536)
        callStack.removeAll()
        running = true

        while running {
            guard pc < bytecode.count else { break }
            let opByte = bytecode[pc]
            pc += 1

            guard let op = Opcode(rawValue: opByte) else {
                running = false
                break
            }

            switch op {
            // MARK: Constants
            case .constI64:
                push(readI64())
            case .constStr:
                push(readU32())
            case .constNull:
                push(0)

            // MARK: Arithmetic
            case .add:
                let b = pop(); let a = pop(); push(a &+ b)
            case .sub:
                let b = pop(); let a = pop(); push(a &- b)
            case .mul:
                let b = pop(); let a = pop(); push(a &* b)
            case .div:
                let b = pop(); let a = pop(); push(b == 0 ? 0 : a / b)
            case .rem:
                let b = pop(); let a = pop(); push(b == 0 ? 0 : a % b)
            case .neg:
                let b = pop(); push(0 &- b)

            // MARK: Comparison
            case .eq:
                let b = pop(); let a = pop(); push(a == b ? 1 : 0)
            case .ne:
                let b = pop(); let a = pop(); push(a != b ? 1 : 0)
            case .lt:
                let b = pop(); let a = pop(); push(a < b ? 1 : 0)
            case .le:
                let b = pop(); let a = pop(); push(a <= b ? 1 : 0)
            case .gt:
                let b = pop(); let a = pop(); push(a > b ? 1 : 0)
            case .ge:
                let b = pop(); let a = pop(); push(a >= b ? 1 : 0)

            // MARK: Logic / Bitwise
            case .and:
                let b = pop(); let a = pop(); push(a & b)
            case .or:
                let b = pop(); let a = pop(); push(a | b)
            case .xor:
                let b = pop(); let a = pop(); push(a ^ b)
            case .not:
                let a = pop(); push(a == 0 ? 1 : 0)
            case .shl:
                let b = pop(); let a = pop(); push(a << b)
            case .shr:
                let b = pop(); let a = pop(); push(a >> b)

            // MARK: Memory
            case .loadLocal:
                let idx = Int(readU16())
                if idx < locals.count { push(locals[idx]) } else { push(0) }
            case .storeLocal:
                let idx = Int(readU16())
                if idx < locals.count { locals[idx] = pop() } else { _ = pop() }
            case .loadGlobal:
                let idx = Int(readU16())
                if idx < globals.count { push(globals[idx]) } else { push(0) }
            case .storeGlobal:
                let idx = Int(readU16())
                if idx < globals.count { globals[idx] = pop() } else { _ = pop() }
            case .pop:
                _ = pop()

            // MARK: Control Flow
            case .br:
                let off = readU32()
                pc = Int(off)
            case .brTrue:
                let off = readU32()
                let a = pop()
                if a != 0 { pc = Int(off) }
            case .brFalse:
                let off = readU32()
                let a = pop()
                if a == 0 { pc = Int(off) }

            // MARK: Calls
            case .ret:
                let v = pop()
                if !callStack.isEmpty {
                    let frame = callStack.removeLast()
                    pc = Int(frame.returnPC)
                    sp = Int(frame.returnSP)
                    locals = frame.returnLocals
                    push(v)
                } else {
                    running = false
                }

            case .call:
                let fnoff = readU32()
                let nargs = Int(bytecode[pc])
                pc += 1

                // Save current frame
                let frame = CallFrame(
                    returnPC: Int64(pc),
                    returnSP: Int64(sp - nargs),
                    returnLocals: locals
                )
                callStack.append(frame)

                // New locals
                locals = Array(repeating: 0, count: 512)

                // Copy args from stack to locals
                for i in 0..<nargs {
                    locals[i] = stack[sp - nargs + i]
                }
                sp -= nargs
                pc = Int(fnoff)

            case .callBuiltin:
                let bid = Int(bytecode[pc])
                pc += 1
                let nargs = Int(bytecode[pc])
                pc += 1

                switch bid {
                case 1: // println (integer)
                    let v = pop()
                    printInt(v, newline: true)
                    push(0)
                case 2: // print (integer)
                    let v = pop()
                    printInt(v, newline: false)
                    push(0)
                case 4: // println (string)
                    let v = Int(pop())
                    if v < strTable.count {
                        var endIdx = v
                        while endIdx < strTable.count && strTable[endIdx] != 0 { endIdx += 1 }
                        let bytes = Array(strTable[v..<endIdx])
                        let s = String(bytes: bytes, encoding: .utf8) ?? ""
                        output(s + "\n")
                    }
                    push(0)
                case 5: // print (string)
                    let v = Int(pop())
                    if v < strTable.count {
                        var endIdx = v
                        while endIdx < strTable.count && strTable[endIdx] != 0 { endIdx += 1 }
                        let bytes = Array(strTable[v..<endIdx])
                        let s = String(bytes: bytes, encoding: .utf8) ?? ""
                        output(s)
                    }
                    push(0)
                case 6: // FADD
                    let b = pop(); let a = pop()
                    let db = Double(bitPattern: UInt64(bitPattern: b))
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    push(Int64(bitPattern: (da + db).bitPattern))
                case 7: // FSUB
                    let b = pop(); let a = pop()
                    let db = Double(bitPattern: UInt64(bitPattern: b))
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    push(Int64(bitPattern: (da - db).bitPattern))
                case 8: // FMUL
                    let b = pop(); let a = pop()
                    let db = Double(bitPattern: UInt64(bitPattern: b))
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    push(Int64(bitPattern: (da * db).bitPattern))
                case 9: // FDIV
                    let b = pop(); let a = pop()
                    let db = Double(bitPattern: UInt64(bitPattern: b))
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    let dr = db == 0.0 ? 0.0 : da / db
                    push(Int64(bitPattern: dr.bitPattern))
                case 10: // F2I
                    let a = pop()
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    push(Int64(da))
                case 11: // I2F
                    let a = pop()
                    let da = Double(a)
                    push(Int64(bitPattern: da.bitPattern))
                case 12: // FPRINT (print float truncated to int)
                    let a = pop()
                    let da = Double(bitPattern: UInt64(bitPattern: a))
                    printInt(Int64(da), newline: true)
                    push(0)
                case 13: // MAKE_FLOAT
                    let fd = pop(); let fv = pop(); let ip = pop()
                    var result = Double(ip)
                    if fv > 0 && fd > 0 {
                        var divisor: Double = 1.0
                        for _ in 0..<fd { divisor *= 10.0 }
                        result += Double(fv) / divisor
                    }
                    push(Int64(bitPattern: result.bitPattern))
                default:
                    sp -= nargs
                    push(0)
                }

            // MARK: Halt
            case .halt:
                running = false
            }
        }
    }

    // MARK: - Stack Helpers

    private func push(_ val: Int64) {
        if sp >= stack.count {
            stack.append(contentsOf: Array(repeating: 0, count: 65536))
        }
        stack[sp] = val
        sp += 1
    }

    private func pop() -> Int64 {
        sp -= 1
        return stack[sp]
    }

    // MARK: - Bytecode Readers

    private func readU16() -> Int64 {
        let v = Int64(bytecode[pc]) | (Int64(bytecode[pc + 1]) << 8)
        pc += 2
        return v
    }

    private func readU32() -> Int64 {
        let v = Int64(UInt32(bytecode[pc]) |
                     (UInt32(bytecode[pc + 1]) << 8) |
                     (UInt32(bytecode[pc + 2]) << 16) |
                     (UInt32(bytecode[pc + 3]) << 24))
        pc += 4
        return v
    }

    private func readI64() -> Int64 {
        let v = Int64(bytecode[pc]) |
            (Int64(bytecode[pc + 1]) << 8) |
            (Int64(bytecode[pc + 2]) << 16) |
            (Int64(bytecode[pc + 3]) << 24) |
            (Int64(bytecode[pc + 4]) << 32) |
            (Int64(bytecode[pc + 5]) << 40) |
            (Int64(bytecode[pc + 6]) << 48) |
            (Int64(bytecode[pc + 7]) << 56)
        pc += 8
        return v
    }

    // MARK: - Output

    /// Print an integer to output (stdout or custom handler)
    private func printInt(_ val: Int64, newline: Bool) {
        var s = String(val)
        if newline { s += "\n" }
        output(s)
    }

    /// Output a string (via handler or stdout)
    private func output(_ s: String) {
        if let handler = outputHandler {
            handler(s)
        } else {
            print(s, terminator: "")
        }
    }

    // MARK: - Public API for iOS

    /// Run a DFVM program from raw data and return output as a string
    public static func run(data: Data) -> String {
        let dfvm = DFVM()
        var output = ""
        dfvm.outputHandler = { s in output += s }
        do {
            try dfvm.load(data: data)
            dfvm.run()
        } catch {
            output = "DFVM Error: \(error)\n"
        }
        return output
    }

    /// Run a DFVM file and return output as a string
    public static func runFile(_ path: String) -> String {
        let dfvm = DFVM()
        var output = ""
        dfvm.outputHandler = { s in output += s }
        do {
            try dfvm.loadFile(path)
            dfvm.run()
        } catch {
            output = "DFVM Error: \(error)\n"
        }
        return output
    }
}
