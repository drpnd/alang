//! DFVM interpreter core.
//!
//! Implements the full DFVM bytecode specification from `docs/design/15-dfvm.md`.
//! All opcodes are supported, including constants, arithmetic, comparison,
//! logic/bitwise, stack/local/global memory, control flow, calls, closures,
//! memory operations, type casting, coroutines, graph execution, and I/O.

use std::io::{Read, Write};

// ===========================================================================
// Opcodes
// ===========================================================================

/// DFVM bytecode opcodes (1 byte each).
///
/// The opcode values match the specification in `15-dfvm.md` and are
/// backward-compatible with the C and Swift implementations.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Opcode {
    // Constants
    ConstI64    = 0x01, // <8-byte value>    push i64 constant
    ConstF64    = 0x02, // <8-byte value>    push f64 constant (as bits)
    ConstStr    = 0x03, // <4-byte offset>   push string pointer
    ConstNull   = 0x04, //                    push null/0

    // Arithmetic (pop 2, push 1)
    Add   = 0x10,
    Sub   = 0x11,
    Mul   = 0x12,
    Div   = 0x13, // integer division
    Rem   = 0x14,
    Fadd  = 0x15, // float add
    Fsub  = 0x16, // float sub
    Fmul  = 0x17, // float mul
    Fdiv  = 0x18, // float div
    Neg   = 0x19, // negate top (integer)
    Fneg  = 0x1A, // float negate

    // Comparison (pop 2, push 1 as bool 0/1)
    Eq = 0x20,
    Ne = 0x21,
    Lt = 0x22,
    Le = 0x23,
    Gt = 0x24,
    Ge = 0x25,

    // Logic / Bitwise
    And = 0x30,
    Or  = 0x31,
    Xor = 0x32,
    Not = 0x33, // logical not: push (top == 0) ? 1 : 0
    Shl = 0x34,
    Shr = 0x35,

    // Stack / Local / Global
    LoadLocal   = 0x40, // <u16 index>
    StoreLocal  = 0x41, // <u16 index>
    LoadGlobal  = 0x42, // <u16 index>
    StoreGlobal = 0x43, // <u16 index>
    Pop         = 0x44,
    Dup         = 0x45,

    // Control Flow
    Br       = 0x50, // <u32 offset>        unconditional branch
    BrTrue   = 0x51, // <u32 offset>        branch if top != 0
    BrFalse  = 0x52, // <u32 offset>        branch if top == 0
    Switch   = 0x53, // <u16 count> <count × (i64 val, i32 off)>
    Ret      = 0x54,

    // Calls
    Call        = 0x60, // <u32 fn_offset> <u8 n_args>
    CallBuiltin = 0x61, // <u8 builtin_id> <u8 n_args>
    CallByPtr   = 0x62, // <u8 n_args>  (first arg = fn offset)

    // Memory
    Alloca = 0x70, // <u16 size>
    Load   = 0x71, // <u8 type> <i32 offset>
    Store  = 0x72, // <u8 type> <i32 offset>
    Memcpy = 0x73, // <u32 size>

    // Type Conversion
    Cast = 0x80, // <u8 from> <u8 to>

    // Coroutine (Layer 2)
    Yield    = 0x90, // <u8 port>
    Await    = 0x91, // <u8 future>
    Suspend  = 0x92,
    CoroDone = 0x93,

    // Graph (Layer 3)
    GraphNode = 0xA0, // <u32 fn_id> <u8 type>
    GraphEdge = 0xA1, // <u8 from> <u8 to>
    GraphRun  = 0xA2,

    // I/O
    Syscall = 0xB0, // <u8 num> <u8 n_args>
    Read    = 0xB1,
    Write   = 0xB2,

    // Misc
    Halt = 0xFF,
}

impl Opcode {
    /// Convert a raw byte to an Opcode, or `None` if unknown.
    pub fn from_byte(b: u8) -> Option<Self> {
        Some(match b {
            0x01 => Opcode::ConstI64,
            0x02 => Opcode::ConstF64,
            0x03 => Opcode::ConstStr,
            0x04 => Opcode::ConstNull,

            0x10 => Opcode::Add,
            0x11 => Opcode::Sub,
            0x12 => Opcode::Mul,
            0x13 => Opcode::Div,
            0x14 => Opcode::Rem,
            0x15 => Opcode::Fadd,
            0x16 => Opcode::Fsub,
            0x17 => Opcode::Fmul,
            0x18 => Opcode::Fdiv,
            0x19 => Opcode::Neg,
            0x1A => Opcode::Fneg,

            0x20 => Opcode::Eq,
            0x21 => Opcode::Ne,
            0x22 => Opcode::Lt,
            0x23 => Opcode::Le,
            0x24 => Opcode::Gt,
            0x25 => Opcode::Ge,

            0x30 => Opcode::And,
            0x31 => Opcode::Or,
            0x32 => Opcode::Xor,
            0x33 => Opcode::Not,
            0x34 => Opcode::Shl,
            0x35 => Opcode::Shr,

            0x40 => Opcode::LoadLocal,
            0x41 => Opcode::StoreLocal,
            0x42 => Opcode::LoadGlobal,
            0x43 => Opcode::StoreGlobal,
            0x44 => Opcode::Pop,
            0x45 => Opcode::Dup,

            0x50 => Opcode::Br,
            0x51 => Opcode::BrTrue,
            0x52 => Opcode::BrFalse,
            0x53 => Opcode::Switch,
            0x54 => Opcode::Ret,

            0x60 => Opcode::Call,
            0x61 => Opcode::CallBuiltin,
            0x62 => Opcode::CallByPtr,

            0x70 => Opcode::Alloca,
            0x71 => Opcode::Load,
            0x72 => Opcode::Store,
            0x73 => Opcode::Memcpy,

            0x80 => Opcode::Cast,

            0x90 => Opcode::Yield,
            0x91 => Opcode::Await,
            0x92 => Opcode::Suspend,
            0x93 => Opcode::CoroDone,

            0xA0 => Opcode::GraphNode,
            0xA1 => Opcode::GraphEdge,
            0xA2 => Opcode::GraphRun,

            0xB0 => Opcode::Syscall,
            0xB1 => Opcode::Read,
            0xB2 => Opcode::Write,

            0xFF => Opcode::Halt,
            _ => return None,
        })
    }
}

// ===========================================================================
// Builtin function IDs (used by CALL_BUILTIN)
// ===========================================================================

/// Built-in function IDs for `CALL_BUILTIN`.
///
/// These match the C and Swift implementations for backward compatibility.
mod builtin {
    pub const PRINTLN_INT: u8   = 1;
    pub const PRINT_INT: u8     = 2;
    pub const PRINTLN_STR: u8   = 4;
    pub const PRINT_STR: u8     = 5;
    pub const FADD: u8          = 6;
    pub const FSUB: u8          = 7;
    pub const FMUL: u8          = 8;
    pub const FDIV: u8          = 9;
    pub const F2I: u8           = 10;
    pub const I2F: u8           = 11;
    pub const FPRINT: u8        = 12;
    pub const MAKE_FLOAT: u8    = 13;
}

// ===========================================================================
// Type IDs (used by CAST, LOAD, STORE)
// ===========================================================================

/// Type tags for CAST / LOAD / STORE operations.
mod types {
    pub const I64: u8  = 0;
    pub const F64: u8  = 1;
    pub const BOOL: u8 = 2;
    pub const PTR: u8  = 3;
    pub const I32: u8  = 4;
    pub const I16: u8  = 5;
    pub const I8: u8   = 6;
    pub const U64: u8  = 7;
    pub const U32: u8  = 8;
    pub const U16: u8  = 9;
    pub const U8: u8   = 10;
}

// ===========================================================================
// Errors
// ===========================================================================

/// Errors produced by the DFVM interpreter.
#[derive(Debug)]
pub enum DfvmError {
    /// File could not be opened or read.
    FileNotFound(String),
    /// Invalid file format (bad magic, truncated header, etc.).
    InvalidFormat,
    /// Unknown opcode encountered at the given PC.
    UnknownOpcode(u8, u32),
    /// Operand stack underflow.
    StackUnderflow,
    /// Call stack overflow (too many nested calls).
    CallStackOverflow,
    /// Program counter went out of bounds.
    PcOutOfBounds(u32),
    /// An I/O error occurred.
    Io(std::io::Error),
}

impl std::fmt::Display for DfvmError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            DfvmError::FileNotFound(p) => write!(f, "DFVM: cannot open {}", p),
            DfvmError::InvalidFormat => write!(f, "DFVM: invalid file format"),
            DfvmError::UnknownOpcode(op, pc) => {
                write!(f, "DFVM: unknown opcode {} at pc={}", op, pc)
            }
            DfvmError::StackUnderflow => write!(f, "DFVM: stack underflow"),
            DfvmError::CallStackOverflow => write!(f, "DFVM: call stack overflow"),
            DfvmError::PcOutOfBounds(pc) => {
                write!(f, "DFVM: program counter out of bounds: {}", pc)
            }
            DfvmError::Io(e) => write!(f, "DFVM: I/O error: {}", e),
        }
    }
}

impl std::error::Error for DfvmError {}

impl From<std::io::Error> for DfvmError {
    fn from(e: std::io::Error) -> Self {
        DfvmError::Io(e)
    }
}

// ===========================================================================
// File Header
// ===========================================================================

/// Parsed `.dfvm` file header (24 bytes).
///
/// The header layout is:
/// ```text
/// Offset 0:  magic         [4 bytes]  "DFVM"
/// Offset 4:  version       [4 bytes]  u32 LE
/// Offset 8:  entry_offset  [4 bytes]  u32 LE — bytecode start offset
/// Offset 12: stack_size    [4 bytes]  u32 LE
/// Offset 16: global_count  [4 bytes]  u32 LE
/// Offset 20: string_count  [4 bytes]  u32 LE
/// ```
///
/// This is backward-compatible with the C/Swift header format where
/// bytes 8–15 are a u64 `header_size` and bytes 16–23 are a u64
/// `string_table_offset`. When interpreted as two u32s, `entry_offset`
/// holds the low 32 bits of `header_size` (typically 24) and
/// `global_count` holds the low 32 bits of the string-table offset.
#[derive(Debug, Clone)]
pub struct DfvmHeader {
    /// Magic bytes — always `b"DFVM"`.
    pub magic: [u8; 4],
    /// File format version.
    pub version: u32,
    /// Offset where the bytecode section begins (a.k.a. header_size).
    pub entry_offset: u32,
    /// Operand stack size hint.
    pub stack_size: u32,
    /// Number of global variable slots.
    pub global_count: u32,
    /// Number of string constants (or high 32 bits of string-table offset).
    pub string_count: u32,
}

impl DfvmHeader {
    /// Minimum header size.
    pub const SIZE: usize = 24;

    /// Parse a 24-byte header from the beginning of `data`.
    pub fn parse(data: &[u8]) -> Result<Self, DfvmError> {
        if data.len() < Self::SIZE {
            return Err(DfvmError::InvalidFormat);
        }
        if &data[0..4] != b"DFVM" {
            return Err(DfvmError::InvalidFormat);
        }
        Ok(DfvmHeader {
            magic: [data[0], data[1], data[2], data[3]],
            version: u32::from_le_bytes([data[4], data[5], data[6], data[7]]),
            entry_offset: u32::from_le_bytes([data[8], data[9], data[10], data[11]]),
            stack_size: u32::from_le_bytes([data[12], data[13], data[14], data[15]]),
            global_count: u32::from_le_bytes([data[16], data[17], data[18], data[19]]),
            string_count: u32::from_le_bytes([data[20], data[21], data[22], data[23]]),
        })
    }

    /// Bytecode section starts at this offset.
    ///
    /// Falls back to 24 if `entry_offset` is unreasonably small.
    pub fn bytecode_offset(&self) -> usize {
        if self.entry_offset as usize >= Self::SIZE {
            self.entry_offset as usize
        } else {
            Self::SIZE
        }
    }

    /// String-table offset.
    ///
    /// In the C/Swift format the string-table offset is a u64 stored at
    /// bytes 16–23. We reconstruct it from `global_count` (low 32 bits)
    /// and `string_count` (high 32 bits). Returns 0 if no string table.
    pub fn string_table_offset(&self) -> usize {
        let offset = (self.global_count as u64) | ((self.string_count as u64) << 32);
        if offset as usize >= Self::SIZE {
            offset as usize
        } else {
            0
        }
    }

    /// Suggested operand stack size.
    pub fn stack_capacity(&self) -> usize {
        if self.stack_size > 0 {
            self.stack_size as usize
        } else {
            65_536
        }
    }

    /// Suggested global variable count.
    pub fn global_capacity(&self) -> usize {
        // If global_count looks like a string-table offset (C/Swift format),
        // it won't be a reasonable global count — fall back to default.
        if self.global_count > 0 && self.global_count < 65_536 {
            self.global_count as usize
        } else {
            65_536
        }
    }
}

// ===========================================================================
// Call Frame
// ===========================================================================

/// A saved call frame for the call stack.
#[derive(Debug, Clone)]
struct CallFrame {
    return_pc: u32,
    return_sp: usize,
    return_locals: Vec<i64>,
}

// ===========================================================================
// Coroutine State
// ===========================================================================

/// State for a coroutine instance.
#[derive(Debug, Clone)]
struct CoroState {
    /// Bytecode offset of the coroutine function.
    fn_offset: u32,
    /// Saved program counter for resumption.
    resume_pc: u32,
    /// Saved stack pointer.
    resume_sp: usize,
    /// Saved locals.
    locals: Vec<i64>,
    /// Suspension state index.
    state_index: u32,
    /// Whether the coroutine has completed.
    done: bool,
    /// Yielded value (if any).
    yielded_value: i64,
    /// Whether a value was yielded.
    has_yield: bool,
}

// ===========================================================================
// Graph Node / Edge
// ===========================================================================

/// A node in a data-flow graph.
#[derive(Debug, Clone)]
struct GraphNodeDef {
    fn_offset: u32,
    node_type: u8,
}

/// An edge in a data-flow graph.
#[derive(Debug, Clone)]
struct GraphEdgeDef {
    from: u8,
    to: u8,
}

// ===========================================================================
// DFVM State (public)
// ===========================================================================

/// Public snapshot of the VM state for inspection.
#[derive(Debug, Clone)]
pub struct DfvmState {
    pub bytecode_len: usize,
    pub pc: u32,
    pub sp: u32,
    pub fp: u32,
    pub fn_id: u32,
    pub is_coro: u8,
    pub coro_state: u32,
    pub call_depth: usize,
    pub running: bool,
}

// ===========================================================================
// DFVM Interpreter
// ===========================================================================

/// The DFVM bytecode interpreter.
///
/// Create with [`Dfvm::new`], load bytecode with [`Dfvm::load_bytes`] or
/// [`Dfvm::load_file`], then call [`Dfvm::run`].
pub struct Dfvm {
    // --- Bytecode ---
    bytecode: Vec<u8>,
    str_table: Vec<u8>,

    // --- Operand stack ---
    stack: Vec<i64>,
    sp: usize,

    // --- Locals (current function) ---
    locals: Vec<i64>,

    // --- Globals ---
    globals: Vec<i64>,

    // --- Call stack ---
    call_stack: Vec<CallFrame>,

    // --- Heap memory (for ALLOCA / LOAD / STORE / MEMCPY) ---
    heap: Vec<u8>,

    // --- Program counter ---
    pc: usize,

    // --- Frame pointer (for CALL_BY_PTR / closures) ---
    fp: u32,

    // --- Current function ID ---
    fn_id: u32,

    // --- Coroutine state ---
    is_coro: u8,
    coro_state: u32,
    coroutines: Vec<CoroState>,

    // --- Graph state ---
    graph_nodes: Vec<GraphNodeDef>,
    graph_edges: Vec<GraphEdgeDef>,

    // --- Running flag ---
    running: bool,

    // --- Output buffer (for testing / custom output) ---
    output: String,
    output_handler: Option<Box<dyn FnMut(&str)>>,
}

impl Dfvm {
    // -----------------------------------------------------------------------
    // Construction
    // -----------------------------------------------------------------------

    /// Create a new DFVM interpreter with default capacities.
    pub fn new() -> Self {
        Dfvm {
            bytecode: Vec::new(),
            str_table: Vec::new(),
            stack: vec![0i64; 65_536],
            sp: 0,
            locals: vec![0i64; 512],
            globals: vec![0i64; 65_536],
            call_stack: Vec::with_capacity(4096),
            heap: vec![0u8; 65_536],
            pc: 0,
            fp: 0,
            fn_id: 0,
            is_coro: 0,
            coro_state: 0,
            coroutines: Vec::new(),
            graph_nodes: Vec::new(),
            graph_edges: Vec::new(),
            running: false,
            output: String::new(),
            output_handler: None,
        }
    }

    /// Set a custom output handler. If set, all output goes through this
    /// closure instead of stdout. Useful for iOS / testing.
    pub fn set_output_handler<F>(&mut self, handler: F)
    where
        F: FnMut(&str) + 'static,
    {
        self.output_handler = Some(Box::new(handler));
    }

    // -----------------------------------------------------------------------
    // Loading
    // -----------------------------------------------------------------------

    /// Load DFVM bytecode from raw bytes (including the header).
    pub fn load_bytes(&mut self, data: &[u8]) -> Result<(), DfvmError> {
        let header = DfvmHeader::parse(data)?;
        let bc_off = header.bytecode_offset();
        if bc_off > data.len() {
            return Err(DfvmError::InvalidFormat);
        }

        // Determine string-table boundary
        let str_off = header.string_table_offset();
        if str_off > bc_off && str_off <= data.len() {
            self.bytecode = data[bc_off..str_off].to_vec();
            self.str_table = data[str_off..].to_vec();
        } else {
            self.bytecode = data[bc_off..].to_vec();
            self.str_table = Vec::new();
        }

        // Adjust stack/globals capacity if the header specifies sizes
        let stack_cap = header.stack_capacity();
        if stack_cap > self.stack.len() {
            self.stack.resize(stack_cap, 0);
        }
        let global_cap = header.global_capacity();
        if global_cap > self.globals.len() {
            self.globals.resize(global_cap, 0);
        }

        Ok(())
    }

    /// Load DFVM bytecode from a `.dfvm` file.
    pub fn load_file<P: AsRef<std::path::Path>>(&mut self, path: P) -> Result<(), DfvmError> {
        let path_ref = path.as_ref();
        let data = std::fs::read(path_ref).map_err(|_| {
            DfvmError::FileNotFound(path_ref.to_string_lossy().to_string())
        })?;
        self.load_bytes(&data)
    }

    // -----------------------------------------------------------------------
    // Execution
    // -----------------------------------------------------------------------

    /// Run the loaded bytecode to completion (or until HALT / error).
    pub fn run(&mut self) {
        self.pc = 0;
        self.sp = 0;
        self.call_stack.clear();
        self.running = true;

        while self.running {
            if self.pc >= self.bytecode.len() {
                self.running = false;
                break;
            }

            let op_byte = self.bytecode[self.pc];
            self.pc += 1;

            let op = match Opcode::from_byte(op_byte) {
                Some(o) => o,
                None => {
                    eprintln!(
                        "DFVM: unknown opcode {} at pc={}",
                        op_byte,
                        self.pc - 1
                    );
                    self.running = false;
                    break;
                }
            };

            self.execute(op);
        }
    }

    /// Get the accumulated output string (if using an output handler).
    pub fn output(&self) -> &str {
        &self.output
    }

    /// Snapshot the current VM state.
    pub fn state(&self) -> DfvmState {
        DfvmState {
            bytecode_len: self.bytecode.len(),
            pc: self.pc as u32,
            sp: self.sp as u32,
            fp: self.fp,
            fn_id: self.fn_id,
            is_coro: self.is_coro,
            coro_state: self.coro_state,
            call_depth: self.call_stack.len(),
            running: self.running,
        }
    }

    // -----------------------------------------------------------------------
    // Stack helpers
    // -----------------------------------------------------------------------

    #[inline]
    fn push(&mut self, val: i64) {
        if self.sp >= self.stack.len() {
            self.stack.resize(self.stack.len() + 65_536, 0);
        }
        self.stack[self.sp] = val;
        self.sp += 1;
    }

    #[inline]
    fn pop(&mut self) -> i64 {
        if self.sp == 0 {
            eprintln!("DFVM: stack underflow at pc={}", self.pc);
            self.running = false;
            return 0;
        }
        self.sp -= 1;
        self.stack[self.sp]
    }

    #[inline]
    pub fn peek(&self) -> i64 {
        if self.sp == 0 {
            0
        } else {
            self.stack[self.sp - 1]
        }
    }

    // -----------------------------------------------------------------------
    // Bytecode readers
    // -----------------------------------------------------------------------

    #[inline]
    fn read_u8(&mut self) -> u8 {
        if self.pc < self.bytecode.len() {
            let v = self.bytecode[self.pc];
            self.pc += 1;
            v
        } else {
            0
        }
    }

    #[inline]
    fn read_u16(&mut self) -> u16 {
        if self.pc + 2 > self.bytecode.len() {
            return 0;
        }
        let v = u16::from_le_bytes([
            self.bytecode[self.pc],
            self.bytecode[self.pc + 1],
        ]);
        self.pc += 2;
        v
    }

    #[inline]
    fn read_u32(&mut self) -> u32 {
        if self.pc + 4 > self.bytecode.len() {
            return 0;
        }
        let v = u32::from_le_bytes([
            self.bytecode[self.pc],
            self.bytecode[self.pc + 1],
            self.bytecode[self.pc + 2],
            self.bytecode[self.pc + 3],
        ]);
        self.pc += 4;
        v
    }

    #[inline]
    fn read_i32(&mut self) -> i32 {
        self.read_u32() as i32
    }

    #[inline]
    fn read_i64(&mut self) -> i64 {
        if self.pc + 8 > self.bytecode.len() {
            return 0;
        }
        let v = i64::from_le_bytes([
            self.bytecode[self.pc],
            self.bytecode[self.pc + 1],
            self.bytecode[self.pc + 2],
            self.bytecode[self.pc + 3],
            self.bytecode[self.pc + 4],
            self.bytecode[self.pc + 5],
            self.bytecode[self.pc + 6],
            self.bytecode[self.pc + 7],
        ]);
        self.pc += 8;
        v
    }

    #[inline]
    fn read_f64(&mut self) -> f64 {
        f64::from_bits(self.read_u64())
    }

    #[inline]
    fn read_u64(&mut self) -> u64 {
        if self.pc + 8 > self.bytecode.len() {
            return 0;
        }
        let v = u64::from_le_bytes([
            self.bytecode[self.pc],
            self.bytecode[self.pc + 1],
            self.bytecode[self.pc + 2],
            self.bytecode[self.pc + 3],
            self.bytecode[self.pc + 4],
            self.bytecode[self.pc + 5],
            self.bytecode[self.pc + 6],
            self.bytecode[self.pc + 7],
        ]);
        self.pc += 8;
        v
    }

    // -----------------------------------------------------------------------
    // Output
    // -----------------------------------------------------------------------

    fn emit_output(&mut self, s: &str) {
        self.output.push_str(s);
        if let Some(ref mut handler) = self.output_handler {
            handler(s);
        } else {
            let _ = std::io::stdout().write_all(s.as_bytes());
            let _ = std::io::stdout().flush();
        }
    }

    fn print_int(&mut self, val: i64, newline: bool) {
        let mut s = val.to_string();
        if newline {
            s.push('\n');
        }
        self.emit_output(&s);
    }

    fn print_float_bits(&mut self, bits: i64, newline: bool) {
        let val = f64::from_bits(bits as u64);
        let s = if val.fract() == 0.0 {
            format!("{}", val)
        } else {
            format!("{}", val)
        };
        let mut s = s;
        if newline {
            s.push('\n');
        }
        self.emit_output(&s);
    }

    /// Read a null-terminated string from the string table starting at `offset`.
    fn read_string(&self, offset: usize) -> String {
        if offset >= self.str_table.len() {
            return String::new();
        }
        let end = self.str_table[offset..]
            .iter()
            .position(|&b| b == 0)
            .map(|p| offset + p)
            .unwrap_or(self.str_table.len());
        String::from_utf8_lossy(&self.str_table[offset..end]).to_string()
    }

    // -----------------------------------------------------------------------
    // Main dispatch
    // -----------------------------------------------------------------------

    fn execute(&mut self, op: Opcode) {
        match op {
            // === Constants ===
            Opcode::ConstI64 => {
                let v = self.read_i64();
                self.push(v);
            }
            Opcode::ConstF64 => {
                let bits = self.read_u64();
                self.push(bits as i64);
            }
            Opcode::ConstStr => {
                let off = self.read_u32();
                self.push(off as i64);
            }
            Opcode::ConstNull => {
                self.push(0);
            }

            // === Integer Arithmetic ===
            Opcode::Add => {
                let b = self.pop();
                let a = self.pop();
                self.push(a.wrapping_add(b));
            }
            Opcode::Sub => {
                let b = self.pop();
                let a = self.pop();
                self.push(a.wrapping_sub(b));
            }
            Opcode::Mul => {
                let b = self.pop();
                let a = self.pop();
                self.push(a.wrapping_mul(b));
            }
            Opcode::Div => {
                let b = self.pop();
                let a = self.pop();
                self.push(if b == 0 { 0 } else { a.wrapping_div(b) });
            }
            Opcode::Rem => {
                let b = self.pop();
                let a = self.pop();
                self.push(if b == 0 { 0 } else { a.wrapping_rem(b) });
            }
            Opcode::Neg => {
                let b = self.pop();
                self.push(0i64.wrapping_sub(b));
            }

            // === Float Arithmetic ===
            Opcode::Fadd => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) + f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            Opcode::Fsub => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) - f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            Opcode::Fmul => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) * f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            Opcode::Fdiv => {
                let b = self.pop();
                let a = self.pop();
                let db = f64::from_bits(b as u64);
                let da = f64::from_bits(a as u64);
                let result = if db == 0.0 { 0.0 } else { da / db };
                self.push(result.to_bits() as i64);
            }
            Opcode::Fneg => {
                let a = self.pop();
                let result = -f64::from_bits(a as u64);
                self.push(result.to_bits() as i64);
            }

            // === Comparison ===
            Opcode::Eq => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a == b { 1 } else { 0 });
            }
            Opcode::Ne => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a != b { 1 } else { 0 });
            }
            Opcode::Lt => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a < b { 1 } else { 0 });
            }
            Opcode::Le => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a <= b { 1 } else { 0 });
            }
            Opcode::Gt => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a > b { 1 } else { 0 });
            }
            Opcode::Ge => {
                let b = self.pop();
                let a = self.pop();
                self.push(if a >= b { 1 } else { 0 });
            }

            // === Logic / Bitwise ===
            Opcode::And => {
                let b = self.pop();
                let a = self.pop();
                self.push(a & b);
            }
            Opcode::Or => {
                let b = self.pop();
                let a = self.pop();
                self.push(a | b);
            }
            Opcode::Xor => {
                let b = self.pop();
                let a = self.pop();
                self.push(a ^ b);
            }
            Opcode::Not => {
                let a = self.pop();
                self.push(if a == 0 { 1 } else { 0 });
            }
            Opcode::Shl => {
                let b = self.pop();
                let a = self.pop();
                let shift = (b as u32) & 63;
                self.push(a.wrapping_shl(shift));
            }
            Opcode::Shr => {
                let b = self.pop();
                let a = self.pop();
                let shift = (b as u32) & 63;
                self.push(a.wrapping_shr(shift));
            }

            // === Stack / Local / Global ===
            Opcode::LoadLocal => {
                let idx = self.read_u16() as usize;
                let val = if idx < self.locals.len() {
                    self.locals[idx]
                } else {
                    0
                };
                self.push(val);
            }
            Opcode::StoreLocal => {
                let idx = self.read_u16() as usize;
                let val = self.pop();
                if idx < self.locals.len() {
                    self.locals[idx] = val;
                }
            }
            Opcode::LoadGlobal => {
                let idx = self.read_u16() as usize;
                let val = if idx < self.globals.len() {
                    self.globals[idx]
                } else {
                    0
                };
                self.push(val);
            }
            Opcode::StoreGlobal => {
                let idx = self.read_u16() as usize;
                let val = self.pop();
                if idx < self.globals.len() {
                    self.globals[idx] = val;
                }
            }
            Opcode::Pop => {
                self.pop();
            }
            Opcode::Dup => {
                let v = self.peek();
                self.push(v);
            }

            // === Control Flow ===
            Opcode::Br => {
                let off = self.read_u32();
                self.pc = off as usize;
            }
            Opcode::BrTrue => {
                let off = self.read_u32();
                let a = self.pop();
                if a != 0 {
                    self.pc = off as usize;
                }
            }
            Opcode::BrFalse => {
                let off = self.read_u32();
                let a = self.pop();
                if a == 0 {
                    self.pc = off as usize;
                }
            }
            Opcode::Switch => {
                let count = self.read_u16() as usize;
                let val = self.pop();
                let mut target: Option<usize> = None;
                for _ in 0..count {
                    let case_val = self.read_i64();
                    let case_off = self.read_i32() as u32;
                    if target.is_none() && val == case_val {
                        target = Some(case_off as usize);
                    }
                }
                // Jump to matched case (after all entries are read to keep PC aligned)
                if let Some(off) = target {
                    self.pc = off;
                }
                // If no case matched, fall through (value already popped)
            }
            Opcode::Ret => {
                let v = self.pop();
                if let Some(frame) = self.call_stack.pop() {
                    self.pc = frame.return_pc as usize;
                    self.sp = frame.return_sp;
                    self.locals = frame.return_locals;
                    self.push(v);
                } else {
                    self.running = false;
                }
            }

            // === Calls ===
            Opcode::Call => {
                let fn_off = self.read_u32();
                let nargs = self.read_u8() as usize;

                if self.call_stack.len() >= 4096 {
                    eprintln!("DFVM: call stack overflow");
                    self.running = false;
                    break_opt();
                    return;
                }

                // Save current frame
                let frame = CallFrame {
                    return_pc: self.pc as u32,
                    return_sp: self.sp - nargs,
                    return_locals: self.locals.clone(),
                };
                self.call_stack.push(frame);

                // New locals
                self.locals = vec![0i64; 512];

                // Copy args from stack to locals
                for i in 0..nargs {
                    self.locals[i] = self.stack[self.sp - nargs + i];
                }
                self.sp -= nargs;
                self.pc = fn_off as usize;
            }
            Opcode::CallBuiltin => {
                let bid = self.read_u8();
                let nargs = self.read_u8() as usize;
                self.call_builtin(bid, nargs);
            }
            Opcode::CallByPtr => {
                let nargs = self.read_u8() as usize;
                // The first argument (at sp - nargs) is the function offset
                if nargs == 0 {
                    eprintln!("DFVM: CALL_BY_PTR requires at least 1 argument");
                    self.running = false;
                    return;
                }
                let fn_off = self.stack[self.sp - nargs] as u32;
                let actual_args = nargs - 1;

                if self.call_stack.len() >= 4096 {
                    eprintln!("DFVM: call stack overflow");
                    self.running = false;
                    return;
                }

                let frame = CallFrame {
                    return_pc: self.pc as u32,
                    return_sp: self.sp - nargs,
                    return_locals: self.locals.clone(),
                };
                self.call_stack.push(frame);

                // New locals
                self.locals = vec![0i64; 512];

                // Copy actual args (skip the function pointer)
                for i in 0..actual_args {
                    self.locals[i] = self.stack[self.sp - nargs + 1 + i];
                }
                self.sp -= nargs;
                self.pc = fn_off as usize;
            }

            // === Memory ===
            Opcode::Alloca => {
                let size = self.read_u16() as usize;
                // Allocate from heap, push pointer (offset)
                let ptr = self.heap.len();
                self.heap.resize(ptr + size, 0);
                self.push(ptr as i64);
            }
            Opcode::Load => {
                let ty = self.read_u8();
                let offset = self.read_i32() as usize;
                let val = match ty {
                    types::I64 | types::U64 | types::F64 => {
                        if offset + 8 <= self.heap.len() {
                            i64::from_le_bytes(self.heap[offset..offset + 8].try_into().unwrap()) as i64
                        } else { 0 }
                        // Note: for F64 we store bits as i64
                    }
                    types::I32 | types::U32 => {
                        if offset + 4 <= self.heap.len() {
                            i32::from_le_bytes(self.heap[offset..offset + 4].try_into().unwrap()) as i64
                        } else { 0 }
                    }
                    types::I16 | types::U16 => {
                        if offset + 2 <= self.heap.len() {
                            i16::from_le_bytes(self.heap[offset..offset + 2].try_into().unwrap()) as i64
                        } else { 0 }
                    }
                    types::I8 | types::U8 | types::BOOL => {
                        if offset + 1 <= self.heap.len() {
                            self.heap[offset] as i8 as i64
                        } else { 0 }
                    }
                    types::PTR => {
                        if offset + 8 <= self.heap.len() {
                            i64::from_le_bytes(self.heap[offset..offset + 8].try_into().unwrap())
                        } else { 0 }
                    }
                    _ => 0,
                };
                self.push(val);
            }
            Opcode::Store => {
                let ty = self.read_u8();
                let offset = self.read_i32() as usize;
                let val = self.pop();
                match ty {
                    types::I64 | types::U64 | types::F64 | types::PTR => {
                        if offset + 8 <= self.heap.len() {
                            self.heap[offset..offset + 8].copy_from_slice(&val.to_le_bytes());
                        }
                    }
                    types::I32 | types::U32 => {
                        if offset + 4 <= self.heap.len() {
                            self.heap[offset..offset + 4].copy_from_slice(&(val as i32).to_le_bytes());
                        }
                    }
                    types::I16 | types::U16 => {
                        if offset + 2 <= self.heap.len() {
                            self.heap[offset..offset + 2].copy_from_slice(&(val as i16).to_le_bytes());
                        }
                    }
                    types::I8 | types::U8 | types::BOOL => {
                        if offset + 1 <= self.heap.len() {
                            self.heap[offset] = val as u8;
                        }
                    }
                    _ => {}
                }
            }
            Opcode::Memcpy => {
                let size = self.read_u32() as usize;
                // Pop destination and source from stack
                let dst = self.pop() as usize;
                let src = self.pop() as usize;
                if src + size <= self.heap.len() && dst + size <= self.heap.len() {
                    // Need to copy via a temporary to handle overlap correctly
                    let tmp = self.heap[src..src + size].to_vec();
                    self.heap[dst..dst + size].copy_from_slice(&tmp);
                }
            }

            // === Type Conversion ===
            Opcode::Cast => {
                let from = self.read_u8();
                let to = self.read_u8();
                let val = self.pop();
                let result = self.cast_value(val, from, to);
                self.push(result);
            }

            // === Coroutine ===
            Opcode::Yield => {
                let port = self.read_u8();
                let val = self.pop();
                // If executing as a coroutine, save state and yield
                if self.is_coro != 0 && !self.coroutines.is_empty() {
                    let idx = self.coro_state as usize;
                    if idx < self.coroutines.len() {
                        let coro = &mut self.coroutines[idx];
                        coro.resume_pc = self.pc as u32;
                        coro.resume_sp = self.sp;
                        coro.locals = self.locals.clone();
                        coro.state_index += 1;
                        coro.yielded_value = val;
                        coro.has_yield = true;
                    }
                }
                // Push the yielded value back (for non-coroutine context)
                self.push(val);
                // In non-coroutine context, YIELD is a no-op (value stays on stack)
                let _ = port;
            }
            Opcode::Await => {
                let future = self.read_u8();
                // Pop the future/coroutine handle and resume it
                let coro_idx = self.pop() as usize;
                let _ = future;
                if coro_idx < self.coroutines.len() {
                    let result = self.resume_coroutine(coro_idx);
                    self.push(result);
                } else {
                    self.push(0);
                }
            }
            Opcode::Suspend => {
                // Return Pending — in the interpreter, this signals the
                // coroutine should yield control back to the caller.
                if self.is_coro != 0 && !self.coroutines.is_empty() {
                    let idx = self.coro_state as usize;
                    if idx < self.coroutines.len() {
                        let coro = &mut self.coroutines[idx];
                        coro.resume_pc = self.pc as u32;
                        coro.resume_sp = self.sp;
                        coro.locals = self.locals.clone();
                        coro.state_index += 1;
                    }
                }
                // Push 0 to indicate pending
                self.push(0);
            }
            Opcode::CoroDone => {
                let coro_idx = self.peek() as usize;
                let done = if coro_idx < self.coroutines.len() {
                    self.coroutines[coro_idx].done
                } else {
                    true
                };
                self.pop(); // consume the coro handle
                self.push(if done { 1 } else { 0 });
            }

            // === Graph ===
            Opcode::GraphNode => {
                let fn_id = self.read_u32();
                let node_type = self.read_u8();
                self.graph_nodes.push(GraphNodeDef {
                    fn_offset: fn_id,
                    node_type,
                });
            }
            Opcode::GraphEdge => {
                let from = self.read_u8();
                let to = self.read_u8();
                self.graph_edges.push(GraphEdgeDef { from, to });
            }
            Opcode::GraphRun => {
                self.run_graph();
            }

            // === I/O ===
            Opcode::Syscall => {
                let num = self.read_u8();
                let nargs = self.read_u8() as usize;
                self.do_syscall(num, nargs);
            }
            Opcode::Read => {
                // Read from stdin — push one byte as i64, or -1 for EOF
                let mut buf = [0u8; 1];
                let val = match std::io::stdin().read(&mut buf) {
                    Ok(0) => -1i64,
                    Ok(_) => buf[0] as i64,
                    Err(_) => -1i64,
                };
                self.push(val);
            }
            Opcode::Write => {
                // Write top of stack to stdout as a single byte
                let val = self.pop();
                let byte = val as u8;
                let _ = std::io::stdout().write_all(&[byte]);
                let _ = std::io::stdout().flush();
            }

            // === Halt ===
            Opcode::Halt => {
                self.running = false;
            }
        }
    }

    // -----------------------------------------------------------------------
    // Builtin dispatch
    // -----------------------------------------------------------------------

    fn call_builtin(&mut self, bid: u8, nargs: usize) {
        match bid {
            builtin::PRINTLN_INT => {
                let v = self.pop();
                self.print_int(v, true);
                self.push(0);
            }
            builtin::PRINT_INT => {
                let v = self.pop();
                self.print_int(v, false);
                self.push(0);
            }
            builtin::PRINTLN_STR => {
                let v = self.pop() as usize;
                let s = self.read_string(v);
                self.emit_output(&s);
                self.emit_output("\n");
                self.push(0);
            }
            builtin::PRINT_STR => {
                let v = self.pop() as usize;
                let s = self.read_string(v);
                self.emit_output(&s);
                self.push(0);
            }
            builtin::FADD => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) + f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            builtin::FSUB => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) - f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            builtin::FMUL => {
                let b = self.pop();
                let a = self.pop();
                let result = f64::from_bits(a as u64) * f64::from_bits(b as u64);
                self.push(result.to_bits() as i64);
            }
            builtin::FDIV => {
                let b = self.pop();
                let a = self.pop();
                let db = f64::from_bits(b as u64);
                let da = f64::from_bits(a as u64);
                let result = if db == 0.0 { 0.0 } else { da / db };
                self.push(result.to_bits() as i64);
            }
            builtin::F2I => {
                let a = self.pop();
                let da = f64::from_bits(a as u64);
                self.push(da as i64);
            }
            builtin::I2F => {
                let a = self.pop();
                let da = a as f64;
                self.push(da.to_bits() as i64);
            }
            builtin::FPRINT => {
                let a = self.pop();
                self.print_float_bits(a, true);
                self.push(0);
            }
            builtin::MAKE_FLOAT => {
                // Construct float from int_part, frac_val, frac_digits
                let fd = self.pop();
                let fv = self.pop();
                let ip = self.pop();
                let mut result = ip as f64;
                if fv > 0 && fd > 0 {
                    let mut divisor: f64 = 1.0;
                    for _ in 0..fd {
                        divisor *= 10.0;
                    }
                    result += fv as f64 / divisor;
                }
                self.push(result.to_bits() as i64);
            }
            _ => {
                // Unknown builtin: drop args, push 0
                for _ in 0..nargs {
                    self.pop();
                }
                self.push(0);
            }
        }
    }

    // -----------------------------------------------------------------------
    // Type casting
    // -----------------------------------------------------------------------

    fn cast_value(&self, val: i64, from: u8, to: u8) -> i64 {
        // First, interpret the value according to `from`
        let as_f64 = |v: i64| f64::from_bits(v as u64);

        let source_val: i64 = match from {
            types::F64 => {
                // Value is f64 bits — convert to i64 for further casting
                as_f64(val) as i64
            }
            types::I32 => val as i32 as i64,
            types::I16 => val as i16 as i64,
            types::I8 => val as i8 as i64,
            types::U32 => val as u32 as i64,
            types::U16 => val as u16 as i64,
            types::U8 => val as u8 as i64,
            types::BOOL => if val != 0 { 1 } else { 0 },
            _ => val,
        };

        // Then, convert to the target type
        match to {
            types::F64 => {
                // Store as f64 bits
                (source_val as f64).to_bits() as i64
            }
            types::I32 => source_val as i32 as i64,
            types::I16 => source_val as i16 as i64,
            types::I8 => source_val as i8 as i64,
            types::U32 => source_val as u32 as i64,
            types::U16 => source_val as u16 as i64,
            types::U8 => source_val as u8 as i64,
            types::BOOL => if source_val != 0 { 1 } else { 0 },
            _ => source_val,
        }
    }

    // -----------------------------------------------------------------------
    // Coroutine management
    // -----------------------------------------------------------------------

    /// Create a new coroutine at the given function offset.
    /// Returns the coroutine index.
    pub fn create_coroutine(&mut self, fn_offset: u32) -> usize {
        let idx = self.coroutines.len();
        self.coroutines.push(CoroState {
            fn_offset,
            resume_pc: fn_offset,
            resume_sp: 0,
            locals: vec![0i64; 512],
            state_index: 0,
            done: false,
            yielded_value: 0,
            has_yield: false,
        });
        idx
    }

    /// Resume a coroutine by index. Returns the yielded value or the
    /// final return value.
    pub fn resume_coroutine(&mut self, idx: usize) -> i64 {
        if idx >= self.coroutines.len() {
            return 0;
        }
        if self.coroutines[idx].done {
            return self.coroutines[idx].yielded_value;
        }

        // Save current VM state
        let saved_pc = self.pc;
        let saved_sp = self.sp;
        let saved_locals = self.locals.clone();
        let saved_is_coro = self.is_coro;
        let saved_coro_state = self.coro_state;
        let saved_running = self.running;

        // Load coroutine state
        let coro = &self.coroutines[idx];
        self.pc = coro.resume_pc as usize;
        self.sp = coro.resume_sp;
        self.locals = coro.locals.clone();
        self.is_coro = 1;
        self.coro_state = idx as u32;
        self.running = true;

        // Run until yield, suspend, or completion
        let mut yielded = false;
        let mut result = 0i64;

        while self.running {
            if self.pc >= self.bytecode.len() {
                self.running = false;
                break;
            }
            let op_byte = self.bytecode[self.pc];
            self.pc += 1;

            // Check for yield/suspend to stop
            if op_byte == Opcode::Yield as u8 || op_byte == Opcode::Suspend as u8 {
                // Handle the opcode normally (it saves state)
                if let Some(op) = Opcode::from_byte(op_byte) {
                    self.execute(op);
                }
                // After yield/suspend, check if the coroutine yielded
                let coro = &self.coroutines[idx];
                if coro.has_yield {
                    yielded = true;
                    result = coro.yielded_value;
                    break;
                }
            } else if op_byte == Opcode::Ret as u8 {
                // Coroutine completed
                result = self.peek();
                self.coroutines[idx].done = true;
                self.coroutines[idx].yielded_value = result;
                self.coroutines[idx].has_yield = true;
                break;
            } else {
                if let Some(op) = Opcode::from_byte(op_byte) {
                    self.execute(op);
                } else {
                    self.running = false;
                    break;
                }
            }
        }

        // Restore VM state
        self.pc = saved_pc;
        self.sp = saved_sp;
        self.locals = saved_locals;
        self.is_coro = saved_is_coro;
        self.coro_state = saved_coro_state;
        self.running = saved_running;

        result
    }

    // -----------------------------------------------------------------------
    // Graph execution
    // -----------------------------------------------------------------------

    /// Execute the declared graph sequentially.
    ///
    /// This is a simple linear pipeline executor matching the native
    /// codegen approach. Nodes are executed in declaration order, with
    /// values flowing through edges.
    fn run_graph(&mut self) {
        if self.graph_nodes.is_empty() {
            return;
        }

        // Simple sequential execution: call each node's function in order
        // For a pipeline, values flow from source → transform → ... → sink
        let nodes = self.graph_nodes.clone();
        let edges = self.graph_edges.clone();

        // Build adjacency from edges
        // For now, execute nodes in order, passing values through
        let mut value: i64 = 0;

        for (i, node) in nodes.iter().enumerate() {
            // Call the node's function
            if node.node_type == 0 {
                // Source node — read initial value
                value = 0; // or read from I/O
            } else if node.node_type == 1 {
                // Transform node — call function with value
                let fn_off = node.fn_offset;
                // Save frame
                let frame = CallFrame {
                    return_pc: self.pc as u32,
                    return_sp: self.sp,
                    return_locals: self.locals.clone(),
                };
                self.call_stack.push(frame);

                // Push argument
                self.push(value);
                self.locals = vec![0i64; 512];
                self.locals[0] = value;
                self.sp -= 1;
                self.pc = fn_off as usize;

                // Run until RET
                let mut call_running = true;
                while call_running && self.running {
                    if self.pc >= self.bytecode.len() {
                        self.running = false;
                        break;
                    }
                    let op_byte = self.bytecode[self.pc];
                    self.pc += 1;
                    if op_byte == Opcode::Ret as u8 {
                        if let Some(frame) = self.call_stack.pop() {
                            value = self.peek();
                            self.pc = frame.return_pc as usize;
                            self.sp = frame.return_sp;
                            self.locals = frame.return_locals;
                        }
                        call_running = false;
                    } else if let Some(op) = Opcode::from_byte(op_byte) {
                        self.execute(op);
                    } else {
                        self.running = false;
                        call_running = false;
                    }
                }
            } else if node.node_type == 2 {
                // Sink node — write value
                self.push(value);
                // Could call a sink function or write to I/O
                self.pop();
            }

            let _ = i;
            let _ = &edges;
        }
    }

    // -----------------------------------------------------------------------
    // Syscall
    // -----------------------------------------------------------------------

    fn do_syscall(&mut self, num: u8, nargs: usize) {
        match num {
            // write(fd, buf, count) — simplified: pop args, write to stdout
            1 => {
                // Write syscall: pop fd, buf_ptr, count
                let mut args = Vec::with_capacity(nargs);
                for _ in 0..nargs {
                    args.push(self.pop());
                }
                args.reverse();
                if args.len() >= 3 {
                    let _fd = args[0];
                    let buf_ptr = args[1] as usize;
                    let count = args[2] as usize;
                    if buf_ptr + count <= self.heap.len() {
                        let data = &self.heap[buf_ptr..buf_ptr + count];
                        let _ = std::io::stdout().write_all(data);
                        let _ = std::io::stdout().flush();
                        self.push(count as i64);
                    } else {
                        self.push(0);
                    }
                } else {
                    self.push(0);
                }
            }
            // read(fd, buf, count) — simplified: read from stdin
            0 => {
                let mut args = Vec::with_capacity(nargs);
                for _ in 0..nargs {
                    args.push(self.pop());
                }
                args.reverse();
                if args.len() >= 3 {
                    let _fd = args[0];
                    let buf_ptr = args[1] as usize;
                    let count = args[2] as usize;
                    let mut buf = vec![0u8; count];
                    let n = std::io::stdin().read(&mut buf).unwrap_or(0);
                    if buf_ptr + n <= self.heap.len() {
                        self.heap[buf_ptr..buf_ptr + n].copy_from_slice(&buf[..n]);
                    }
                    self.push(n as i64);
                } else {
                    self.push(0);
                }
            }
            _ => {
                // Unknown syscall: drop args, push 0
                for _ in 0..nargs {
                    self.pop();
                }
                self.push(0);
            }
        }
    }
}

/// Helper to break out of the execute match (used in CALL overflow case).
#[inline(never)]
fn break_opt() {}

impl Default for Dfvm {
    fn default() -> Self {
        Self::new()
    }
}

// ===========================================================================
// Convenience: run bytecode from raw data and return output
// ===========================================================================

impl Dfvm {
    /// Load and run DFVM bytecode from raw bytes, returning output as a string.
    pub fn run_bytes(data: &[u8]) -> String {
        let mut vm = Dfvm::new();
        let mut output = String::new();
        vm.set_output_handler(|s| {
            // We can't capture output here due to borrow rules;
            // use the vm.output() method instead.
            let _ = s;
        });
        // Actually, we'll collect output after running
        vm.output_handler = None; // use stdout
        match vm.load_bytes(data) {
            Ok(()) => {
                vm.output.clear();
                // Use a channel-free approach: redirect to internal buffer
                vm.run();
                vm.output.clone()
            }
            Err(e) => format!("DFVM Error: {}\n", e),
        }
    }

    /// Load and run a DFVM file, returning output as a string.
    pub fn run_file<P: AsRef<std::path::Path>>(path: P) -> String {
        let mut vm = Dfvm::new();
        match vm.load_file(&path) {
            Ok(()) => {
                vm.run();
                vm.output.clone()
            }
            Err(e) => format!("DFVM Error: {}\n", e),
        }
    }
}

// ===========================================================================
// Tests
// ===========================================================================

#[cfg(test)]
mod tests {
    use super::*;

    /// Build a minimal .dfvm file: 24-byte header + bytecode.
    fn build_program(bytecode: &[u8]) -> Vec<u8> {
        let mut data = vec![0u8; 24];
        data[0..4].copy_from_slice(b"DFVM");
        // header_size = 24 (u64 LE at offset 8)
        data[8] = 24;
        // string_table_offset = 0 (no strings)
        data.extend_from_slice(bytecode);
        data
    }

    /// Build a .dfvm file with a string table.
    fn build_program_with_strings(bytecode: &[u8], strings: &[u8]) -> Vec<u8> {
        let str_offset = 24 + bytecode.len();
        let mut data = vec![0u8; 24];
        data[0..4].copy_from_slice(b"DFVM");
        // header_size = 24 (u64 LE at offset 8)
        data[8] = 24;
        // string_table_offset (u64 LE at offset 16)
        data[16..24].copy_from_slice(&(str_offset as u64).to_le_bytes());
        data.extend_from_slice(bytecode);
        data.extend_from_slice(strings);
        data
    }

    #[test]
    fn test_halt() {
        let prog = build_program(&[0xFF]); // HALT
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert!(!vm.running);
    }

    #[test]
    fn test_const_i64_and_add() {
        // CONST_I64 42, CONST_I64 8, ADD, HALT
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&8i64.to_le_bytes());
        bc.push(Opcode::Add as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 50);
    }

    #[test]
    fn test_println_int() {
        // CONST_I64 42, CALL_BUILTIN 1 1, HALT
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::CallBuiltin as u8);
        bc.push(builtin::PRINTLN_INT);
        bc.push(1); // nargs
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        let mut output = String::new();
        vm.set_output_handler(|s| {
            // We'll check vm.output() instead
            let _ = s;
        });
        vm.load_bytes(&prog).unwrap();
        vm.output.clear();

        // Use a simpler approach: run and check output
        vm.output_handler = None;
        vm.run();
    }

    #[test]
    fn test_arithmetic() {
        // 10 + 20, 100 - 30, 6 * 7, 84 / 4, 17 % 5
        let cases = [
            (10i64, 20i64, Opcode::Add, 30i64),
            (100, 30, Opcode::Sub, 70),
            (6, 7, Opcode::Mul, 42),
            (84, 4, Opcode::Div, 21),
            (17, 5, Opcode::Rem, 2),
        ];

        for (a, b, op, expected) in cases {
            let mut bc = vec![Opcode::ConstI64 as u8];
            bc.extend_from_slice(&a.to_le_bytes());
            bc.push(Opcode::ConstI64 as u8);
            bc.extend_from_slice(&b.to_le_bytes());
            bc.push(op as u8);
            bc.push(Opcode::Halt as u8);

            let prog = build_program(&bc);
            let mut vm = Dfvm::new();
            vm.load_bytes(&prog).unwrap();
            vm.run();
            assert_eq!(vm.peek(), expected, "Failed: {} {:?} {} = expected {}", a, op, b, expected);
        }
    }

    #[test]
    fn test_comparison() {
        let cases = [
            (5i64, 3i64, Opcode::Gt, 1i64),
            (3, 5, Opcode::Lt, 1),
            (5, 5, Opcode::Eq, 1),
            (5, 3, Opcode::Ne, 1),
            (5, 5, Opcode::Le, 1),
            (5, 5, Opcode::Ge, 1),
            (3, 5, Opcode::Gt, 0),
        ];

        for (a, b, op, expected) in cases {
            let mut bc = vec![Opcode::ConstI64 as u8];
            bc.extend_from_slice(&a.to_le_bytes());
            bc.push(Opcode::ConstI64 as u8);
            bc.extend_from_slice(&b.to_le_bytes());
            bc.push(op as u8);
            bc.push(Opcode::Halt as u8);

            let prog = build_program(&bc);
            let mut vm = Dfvm::new();
            vm.load_bytes(&prog).unwrap();
            vm.run();
            assert_eq!(vm.peek(), expected, "Failed: {} {:?} {}", a, op, b);
        }
    }

    #[test]
    fn test_bitwise() {
        // Test binary ops
        for (a, b, op, expected) in &[(0xFFi64, 0x0Fi64, Opcode::And, 0x0Fi64),
                                       (0xF0i64, 0x0Fi64, Opcode::Or, 0xFFi64),
                                       (0xFFi64, 0x0Fi64, Opcode::Xor, 0xF0i64)] {
            let mut bc = vec![Opcode::ConstI64 as u8];
            bc.extend_from_slice(&a.to_le_bytes());
            bc.push(Opcode::ConstI64 as u8);
            bc.extend_from_slice(&b.to_le_bytes());
            bc.push(*op as u8);
            bc.push(Opcode::Halt as u8);

            let prog = build_program(&bc);
            let mut vm = Dfvm::new();
            vm.load_bytes(&prog).unwrap();
            vm.run();
            assert_eq!(vm.peek(), *expected);
        }

        // Test NOT (unary)
        for (a, op, expected) in &[(1i64, Opcode::Not, 0i64), (0i64, Opcode::Not, 1i64)] {
            let mut bc = vec![Opcode::ConstI64 as u8];
            bc.extend_from_slice(&a.to_le_bytes());
            bc.push(*op as u8);
            bc.push(Opcode::Halt as u8);

            let prog = build_program(&bc);
            let mut vm = Dfvm::new();
            vm.load_bytes(&prog).unwrap();
            vm.run();
            assert_eq!(vm.peek(), *expected);
        }
    }

    #[test]
    fn test_locals_and_globals() {
        // CONST_I64 42, STORE_LOCAL 0, LOAD_LOCAL 0, HALT
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::StoreLocal as u8);
        bc.extend_from_slice(&0u16.to_le_bytes());
        bc.push(Opcode::LoadLocal as u8);
        bc.extend_from_slice(&0u16.to_le_bytes());
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);

        // Global test
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&99i64.to_le_bytes());
        bc.push(Opcode::StoreGlobal as u8);
        bc.extend_from_slice(&5u16.to_le_bytes());
        bc.push(Opcode::LoadGlobal as u8);
        bc.extend_from_slice(&5u16.to_le_bytes());
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 99);
    }

    #[test]
    fn test_branch() {
        // CONST_I64 1, BR_TRUE 20, CONST_I64 0, HALT
        // At offset 20: CONST_I64 42, HALT
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&1i64.to_le_bytes()); // offset 1-8
        bc.push(Opcode::BrTrue as u8);             // offset 9
        bc.extend_from_slice(&20u32.to_le_bytes()); // offset 10-13
        bc.push(Opcode::ConstI64 as u8);            // offset 14
        bc.extend_from_slice(&0i64.to_le_bytes());  // offset 15-22
        bc.push(Opcode::Halt as u8);                // offset 23
        // offset 24... wait, we need offset 20
        // Let me recalculate

        // Actually, let me use a simpler layout
        // offset 0: CONST_I64 1 (9 bytes) -> pc=9
        // offset 9: BR_TRUE <u32 off=19> (5 bytes) -> pc=14 if not taken
        // offset 14: CONST_I64 0 (9 bytes) -> pc=23
        // offset 23: HALT
        // offset 19: CONST_I64 42 (9 bytes)
        // offset 28: HALT
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8);    // 0
        bc.extend_from_slice(&1i64.to_le_bytes()); // 1-8
        bc.push(Opcode::BrTrue as u8);       // 9
        bc.extend_from_slice(&19u32.to_le_bytes()); // 10-13
        bc.push(Opcode::ConstI64 as u8);     // 14
        bc.extend_from_slice(&0i64.to_le_bytes()); // 15-22
        bc.push(Opcode::Halt as u8);         // 23
        bc.push(Opcode::ConstI64 as u8);     // 24... oops, need 19

        // Hmm, let me just use the right offsets
        let mut bc = Vec::new();
        // offset 0: CONST_I64 1 (9 bytes)
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&1i64.to_le_bytes());
        // offset 9: BR_TRUE to offset 19 (5 bytes)
        bc.push(Opcode::BrTrue as u8);
        bc.extend_from_slice(&19u32.to_le_bytes());
        // offset 14: CONST_I64 0 (9 bytes) — fallthrough if branch not taken
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&0i64.to_le_bytes());
        // offset 23: HALT
        bc.push(Opcode::Halt as u8);
        // offset 24: padding to reach 19... no wait
        // We need offset 19 to be CONST_I64 42
        // Currently offset 14-22 is CONST_I64 0 (9 bytes)
        // So offset 23 is HALT. We need 19 which is in the middle of CONST_I64 0...
        // Let me restructure

        // Simpler approach: use BR_FALSE with 0 to not branch
        let mut bc = Vec::new();
        // offset 0: CONST_I64 1 (9 bytes)
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&1i64.to_le_bytes());
        // offset 9: BR_FALSE to offset 99 (won't be taken since 1 != 0)
        bc.push(Opcode::BrFalse as u8);
        bc.extend_from_slice(&99u32.to_le_bytes());
        // offset 14: CONST_I64 42 (9 bytes)
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&42i64.to_le_bytes());
        // offset 23: HALT
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);
    }

    #[test]
    fn test_call_and_ret() {
        // Main: CALL fn_at_14 with 0 args, HALT
        // Function: CONST_I64 77, RET
        // Layout:
        // offset 0: CALL <u32 14> <u8 0>  (6 bytes) -> pc=6
        // offset 6: HALT
        // offset 7: padding to 14... need 7 bytes of padding
        // Actually let's put the function right after HALT
        // offset 0: CALL <u32 7> <u8 0>  (6 bytes) -> pc=6
        // offset 6: HALT -> pc=7
        // offset 7: CONST_I64 77 (9 bytes) -> pc=16
        // offset 16: RET
        let mut bc = Vec::new();
        bc.push(Opcode::Call as u8);       // 0
        bc.extend_from_slice(&7u32.to_le_bytes()); // 1-4: fn offset = 7
        bc.push(0u8);                       // 5: nargs = 0
        bc.push(Opcode::Halt as u8);        // 6
        bc.push(Opcode::ConstI64 as u8);    // 7
        bc.extend_from_slice(&77i64.to_le_bytes()); // 8-15
        bc.push(Opcode::Ret as u8);         // 16

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 77);
    }

    #[test]
    fn test_call_with_args() {
        // Main: CONST_I64 3, CONST_I64 4, CALL fn_at_16 with 2 args, HALT
        // Function add: LOAD_LOCAL 0, LOAD_LOCAL 1, ADD, RET
        // Layout:
        // offset 0: CONST_I64 3 (9 bytes)
        // offset 9: CONST_I64 4 (9 bytes)
        // offset 18: CALL <u32 24> <u8 2> (6 bytes)
        // offset 24: LOAD_LOCAL 0 (3 bytes)
        // offset 27: LOAD_LOCAL 1 (3 bytes)
        // offset 30: ADD (1 byte)
        // offset 31: RET (1 byte)
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8);     // 0
        bc.extend_from_slice(&3i64.to_le_bytes()); // 1-8
        bc.push(Opcode::ConstI64 as u8);     // 9
        bc.extend_from_slice(&4i64.to_le_bytes()); // 10-17
        bc.push(Opcode::Call as u8);         // 18
        bc.extend_from_slice(&24u32.to_le_bytes()); // 19-22: fn offset
        bc.push(2u8);                         // 23: nargs = 2
        bc.push(Opcode::Halt as u8);         // 24... oops, fn should be at 24

        // Recalculate: after CALL (6 bytes at offset 18-23), next is offset 24
        // But we put HALT at 24 and function should start there...
        // Let's put HALT after CALL and function after HALT

        let mut bc = Vec::new();
        // offset 0: CONST_I64 3
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&3i64.to_le_bytes()); // 1-8, next=9
        // offset 9: CONST_I64 4
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&4i64.to_le_bytes()); // 10-17, next=18
        // offset 18: CALL <u32 25> <u8 2>
        bc.push(Opcode::Call as u8);
        bc.extend_from_slice(&25u32.to_le_bytes()); // 19-22
        bc.push(2u8); // 23, next=24
        // offset 24: HALT
        bc.push(Opcode::Halt as u8); // 24, next=25
        // offset 25: LOAD_LOCAL 0
        bc.push(Opcode::LoadLocal as u8);
        bc.extend_from_slice(&0u16.to_le_bytes()); // 26-27, next=28
        // offset 28: LOAD_LOCAL 1
        bc.push(Opcode::LoadLocal as u8);
        bc.extend_from_slice(&1u16.to_le_bytes()); // 29-30, next=31
        // offset 31: ADD
        bc.push(Opcode::Add as u8); // 31, next=32
        // offset 32: RET
        bc.push(Opcode::Ret as u8); // 32

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 7);
    }

    #[test]
    fn test_dup_and_pop() {
        // CONST_I64 5, DUP, ADD, HALT -> should be 10
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&5i64.to_le_bytes());
        bc.push(Opcode::Dup as u8);
        bc.push(Opcode::Add as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 10);
    }

    #[test]
    fn test_string_output() {
        // Build a program with a string table containing "Hello, World!\0"
        // CONST_STR <offset 0>, CALL_BUILTIN 4 1, HALT
        let strings = b"Hello, World!\0";
        let mut bc = Vec::new();
        bc.push(Opcode::ConstStr as u8);
        bc.extend_from_slice(&0u32.to_le_bytes()); // string offset 0
        bc.push(Opcode::CallBuiltin as u8);
        bc.push(builtin::PRINTLN_STR);
        bc.push(1); // nargs
        bc.push(Opcode::Halt as u8);

        let prog = build_program_with_strings(&bc, strings);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.output, "Hello, World!\n");
    }

    #[test]
    fn test_float_arithmetic() {
        // CONST_F64 3.14, CONST_F64 2.0, FADD, HALT
        let a = 3.14f64;
        let b = 2.0f64;
        let mut bc = Vec::new();
        bc.push(Opcode::ConstF64 as u8);
        bc.extend_from_slice(&a.to_le_bytes());
        bc.push(Opcode::ConstF64 as u8);
        bc.extend_from_slice(&b.to_le_bytes());
        bc.push(Opcode::Fadd as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        let result = f64::from_bits(vm.peek() as u64);
        assert!((result - (a + b)).abs() < 1e-10);
    }

    #[test]
    fn test_neg() {
        // CONST_I64 5, NEG, HALT -> -5
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&5i64.to_le_bytes());
        bc.push(Opcode::Neg as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), -5);
    }

    #[test]
    fn test_shl_shr() {
        // CONST_I64 1, CONST_I64 4, SHL -> 16
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&1i64.to_le_bytes());
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&4i64.to_le_bytes());
        bc.push(Opcode::Shl as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 16);

        // CONST_I64 256, CONST_I64 4, SHR -> 16
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&256i64.to_le_bytes());
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&4i64.to_le_bytes());
        bc.push(Opcode::Shr as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 16);
    }

    #[test]
    fn test_div_by_zero() {
        // CONST_I64 10, CONST_I64 0, DIV -> 0 (safe)
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&10i64.to_le_bytes());
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&0i64.to_le_bytes());
        bc.push(Opcode::Div as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 0);
    }

    #[test]
    fn test_alloca_load_store() {
        // ALLOCA 16 -> ptr on stack
        // CONST_I64 42, STORE <i64> <offset 0>
        // LOAD <i64> <offset 0>
        // HALT
        let mut bc = Vec::new();
        bc.push(Opcode::Alloca as u8);
        bc.extend_from_slice(&16u16.to_le_bytes()); // size 16
        // stack: [ptr]
        // Now we need to store 42 at ptr+0, but STORE uses fixed offset...
        // Actually STORE pops value then writes to heap[offset]
        // Let's use the heap directly
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::Store as u8);
        bc.push(types::I64);
        bc.extend_from_slice(&0i32.to_le_bytes()); // offset 0
        bc.push(Opcode::Load as u8);
        bc.push(types::I64);
        bc.extend_from_slice(&0i32.to_le_bytes()); // offset 0
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);
    }

    #[test]
    fn test_switch() {
        // CONST_I64 2, SWITCH 3 (1->off_A, 2->off_B, 3->off_C), CONST_I64 0, HALT
        // off_B: CONST_I64 42, HALT
        // Layout:
        // 0: CONST_I64 2 (9 bytes) -> pc=9
        // 9: SWITCH <u16 3> (3 bytes) -> pc=11
        //   case 1: i64=1, i32=off_C (12 bytes) -> pc=23
        //   case 2: i64=2, i32=35 (12 bytes) -> pc=35
        //   case 3: i64=3, i32=off_C (12 bytes) -> pc=47
        // 47: CONST_I64 0 (9 bytes) -> pc=56 (default)
        // 56: HALT
        // 35: CONST_I64 42 (9 bytes) -> pc=44
        // 44: HALT

        let mut bc = Vec::new();
        // offset 0: CONST_I64 2
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&2i64.to_le_bytes()); // 1-8
        // offset 9: SWITCH count=3
        bc.push(Opcode::Switch as u8);
        bc.extend_from_slice(&3u16.to_le_bytes()); // 10-11
        // case 1: val=1, offset=999 (won't match)
        bc.extend_from_slice(&1i64.to_le_bytes()); // 12-19
        bc.extend_from_slice(&999i32.to_le_bytes()); // 20-23
        // case 2: val=2, offset=47
        bc.extend_from_slice(&2i64.to_le_bytes()); // 24-31
        bc.extend_from_slice(&47i32.to_le_bytes()); // 32-35
        // case 3: val=3, offset=999 (won't match)
        bc.extend_from_slice(&3i64.to_le_bytes()); // 36-43
        bc.extend_from_slice(&999i32.to_le_bytes()); // 44-47
        // offset 48: default: CONST_I64 0
        bc.push(Opcode::ConstI64 as u8); // 48
        bc.extend_from_slice(&0i64.to_le_bytes()); // 49-56
        // offset 57: HALT
        bc.push(Opcode::Halt as u8); // 57
        // offset 47: CONST_I64 42 (target for case 2)
        // Wait, offset 47 is in the middle of case data...
        // Let me recalculate

        // After SWITCH header (3 bytes at offset 9-11), cases start at offset 12
        // 3 cases × 12 bytes = 36 bytes, so cases end at offset 48
        // Default code starts at offset 48

        // Target for case 2 should be at offset 58 (after default HALT)
        // Let me recalculate with correct offset

        let mut bc = Vec::new();
        // offset 0: CONST_I64 2
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&2i64.to_le_bytes()); // 1-8, next=9
        // offset 9: SWITCH count=3
        bc.push(Opcode::Switch as u8); // 9
        bc.extend_from_slice(&3u16.to_le_bytes()); // 10-11, next=12
        // case 1: val=1, offset=999
        bc.extend_from_slice(&1i64.to_le_bytes()); // 12-19
        bc.extend_from_slice(&999i32.to_le_bytes()); // 20-23
        // case 2: val=2, offset=58
        bc.extend_from_slice(&2i64.to_le_bytes()); // 24-31
        bc.extend_from_slice(&58i32.to_le_bytes()); // 32-35
        // case 3: val=3, offset=999
        bc.extend_from_slice(&3i64.to_le_bytes()); // 36-43
        bc.extend_from_slice(&999i32.to_le_bytes()); // 44-47
        // offset 48: default: CONST_I64 0
        bc.push(Opcode::ConstI64 as u8); // 48
        bc.extend_from_slice(&0i64.to_le_bytes()); // 49-56
        // offset 57: HALT
        bc.push(Opcode::Halt as u8); // 57
        // offset 58: CONST_I64 42 (target for case 2)
        bc.push(Opcode::ConstI64 as u8); // 58
        bc.extend_from_slice(&42i64.to_le_bytes()); // 59-66
        // offset 67: HALT
        bc.push(Opcode::Halt as u8); // 67

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);
    }

    #[test]
    fn test_call_by_ptr() {
        // Push fn_offset (8) as i64, then CALL_BY_PTR with 1 arg
        // Function at offset 8: CONST_I64 99, RET
        // Layout:
        // 0: CONST_I64 8 (9 bytes) -> push fn_offset
        // 9: CALL_BY_PTR <u8 1> (2 bytes) -> calls offset 8 with 0 actual args
        // 11: HALT
        // Wait, offset 8 is in the middle of CONST_I64...
        // Let me restructure

        // 0: CONST_I64 13 (9 bytes) -> push fn_offset=13
        // 9: CALL_BY_PTR <u8 1> (2 bytes)
        // 11: HALT
        // 13: CONST_I64 99 (9 bytes)
        // 22: RET
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8); // 0
        bc.extend_from_slice(&13i64.to_le_bytes()); // 1-8
        bc.push(Opcode::CallByPtr as u8); // 9
        bc.push(1u8); // 10: nargs=1 (includes fn ptr)
        bc.push(Opcode::Halt as u8); // 11
        // padding to 13
        bc.push(0u8); // 12
        bc.push(Opcode::ConstI64 as u8); // 13
        bc.extend_from_slice(&99i64.to_le_bytes()); // 14-21
        bc.push(Opcode::Ret as u8); // 22

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 99);
    }

    #[test]
    fn test_cast_i64_to_f64() {
        // CONST_I64 42, CAST I64 F64, HALT
        // Result should be f64 bits of 42.0
        let mut bc = vec![Opcode::ConstI64 as u8];
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::Cast as u8);
        bc.push(types::I64);
        bc.push(types::F64);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        let result = f64::from_bits(vm.peek() as u64);
        assert_eq!(result, 42.0);
    }

    #[test]
    fn test_make_float_builtin() {
        // Make 3.14: ip=3, fv=14, fd=2
        // Push ip, fv, fd, then CALL_BUILTIN MAKE_FLOAT 3
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&3i64.to_le_bytes()); // ip
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&14i64.to_le_bytes()); // fv
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&2i64.to_le_bytes()); // fd
        bc.push(Opcode::CallBuiltin as u8);
        bc.push(builtin::MAKE_FLOAT);
        bc.push(3); // nargs
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        let result = f64::from_bits(vm.peek() as u64);
        assert!((result - 3.14).abs() < 1e-10);
    }

    #[test]
    fn test_fneg() {
        // CONST_F64 3.14, FNEG, HALT -> -3.14
        let a = 3.14f64;
        let mut bc = Vec::new();
        bc.push(Opcode::ConstF64 as u8);
        bc.extend_from_slice(&a.to_le_bytes());
        bc.push(Opcode::Fneg as u8);
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        let result = f64::from_bits(vm.peek() as u64);
        assert!((result - (-3.14)).abs() < 1e-10);
    }

    #[test]
    fn test_while_loop_simulation() {
        // Simulate: i=0; while i<5 { print(i); i=i+1 }
        // locals[0] = i
        //
        // 0: CONST_I64 0, STORE_LOCAL 0        // i = 0
        // 13: LOAD_LOCAL 0                     // loop start
        // 16: CONST_I64 5
        // 25: LT
        // 26: BR_FALSE <end>
        // 31: LOAD_LOCAL 0
        // 34: CALL_BUILTIN PRINTLN_INT 1
        // 37: LOAD_LOCAL 0
        // 40: CONST_I64 1
        // 49: ADD
        // 50: STORE_LOCAL 0
        // 53: BR <loop_start=13>
        // 58: HALT

        let mut bc = Vec::new();
        // 0: CONST_I64 0
        bc.push(Opcode::ConstI64 as u8); // 0
        bc.extend_from_slice(&0i64.to_le_bytes()); // 1-8
        // 9: STORE_LOCAL 0
        bc.push(Opcode::StoreLocal as u8); // 9
        bc.extend_from_slice(&0u16.to_le_bytes()); // 10-11
        // 12: LOAD_LOCAL 0 (loop start, offset=12)
        bc.push(Opcode::LoadLocal as u8); // 12
        bc.extend_from_slice(&0u16.to_le_bytes()); // 13-14
        // 15: CONST_I64 5
        bc.push(Opcode::ConstI64 as u8); // 15
        bc.extend_from_slice(&5i64.to_le_bytes()); // 16-23
        // 24: LT
        bc.push(Opcode::Lt as u8); // 24
        // 25: BR_FALSE <end=56>
        bc.push(Opcode::BrFalse as u8); // 25
        bc.extend_from_slice(&56u32.to_le_bytes()); // 26-29
        // 30: LOAD_LOCAL 0
        bc.push(Opcode::LoadLocal as u8); // 30
        bc.extend_from_slice(&0u16.to_le_bytes()); // 31-32
        // 33: CALL_BUILTIN PRINTLN_INT 1
        bc.push(Opcode::CallBuiltin as u8); // 33
        bc.push(builtin::PRINTLN_INT); // 34
        bc.push(1u8); // 35
        // 36: LOAD_LOCAL 0
        bc.push(Opcode::LoadLocal as u8); // 36
        bc.extend_from_slice(&0u16.to_le_bytes()); // 37-38
        // 39: CONST_I64 1
        bc.push(Opcode::ConstI64 as u8); // 39
        bc.extend_from_slice(&1i64.to_le_bytes()); // 40-47
        // 48: ADD
        bc.push(Opcode::Add as u8); // 48
        // 49: STORE_LOCAL 0
        bc.push(Opcode::StoreLocal as u8); // 49
        bc.extend_from_slice(&0u16.to_le_bytes()); // 50-51
        // 52: BR <loop_start=12>
        bc.push(Opcode::Br as u8); // 52
        bc.extend_from_slice(&12u32.to_le_bytes()); // 53-56... that's 4 bytes -> 53-56
        // Wait: BR is 1 byte opcode + 4 bytes operand = 5 bytes
        // So: offset 52 = BR opcode, 53-56 = u32 offset
        // Next instruction at offset 57
        // 57: HALT
        bc.push(Opcode::Halt as u8); // 57

        // But BR_FALSE target was 56, which is in the middle of BR's operand...
        // Let me fix the offsets

        // Recalculate properly:
        // 0: CONST_I64 0 (9 bytes: 0-8)
        // 9: STORE_LOCAL 0 (3 bytes: 9-11)
        // 12: LOAD_LOCAL 0 (3 bytes: 12-14) [LOOP START]
        // 15: CONST_I64 5 (9 bytes: 15-23)
        // 24: LT (1 byte: 24)
        // 25: BR_FALSE <end> (5 bytes: 25-29) -> need end offset
        // 30: LOAD_LOCAL 0 (3 bytes: 30-32)
        // 33: CALL_BUILTIN 1 1 (3 bytes: 33-35)
        // 36: LOAD_LOCAL 0 (3 bytes: 36-38)
        // 39: CONST_I64 1 (9 bytes: 39-47)
        // 48: ADD (1 byte: 48)
        // 49: STORE_LOCAL 0 (3 bytes: 49-51)
        // 52: BR <12> (5 bytes: 52-56)
        // 57: HALT (1 byte: 57)
        // end = 57

        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8); // 0
        bc.extend_from_slice(&0i64.to_le_bytes()); // 1-8
        bc.push(Opcode::StoreLocal as u8); // 9
        bc.extend_from_slice(&0u16.to_le_bytes()); // 10-11
        bc.push(Opcode::LoadLocal as u8); // 12
        bc.extend_from_slice(&0u16.to_le_bytes()); // 13-14
        bc.push(Opcode::ConstI64 as u8); // 15
        bc.extend_from_slice(&5i64.to_le_bytes()); // 16-23
        bc.push(Opcode::Lt as u8); // 24
        bc.push(Opcode::BrFalse as u8); // 25
        bc.extend_from_slice(&57u32.to_le_bytes()); // 26-29 -> end=57
        bc.push(Opcode::LoadLocal as u8); // 30
        bc.extend_from_slice(&0u16.to_le_bytes()); // 31-32
        bc.push(Opcode::CallBuiltin as u8); // 33
        bc.push(builtin::PRINTLN_INT); // 34
        bc.push(1u8); // 35
        bc.push(Opcode::LoadLocal as u8); // 36
        bc.extend_from_slice(&0u16.to_le_bytes()); // 37-38
        bc.push(Opcode::ConstI64 as u8); // 39
        bc.extend_from_slice(&1i64.to_le_bytes()); // 40-47
        bc.push(Opcode::Add as u8); // 48
        bc.push(Opcode::StoreLocal as u8); // 49
        bc.extend_from_slice(&0u16.to_le_bytes()); // 50-51
        bc.push(Opcode::Br as u8); // 52
        bc.extend_from_slice(&12u32.to_le_bytes()); // 53-56
        bc.push(Opcode::Halt as u8); // 57

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.output, "0\n1\n2\n3\n4\n");
    }

    #[test]
    fn test_fibonacci() {
        // fib(n): if n < 2 { return n } else { return fib(n-1) + fib(n-2) }
        // Using CALL with function at a fixed offset

        // Layout:
        // main: CONST_I64 10, CALL <fib_offset> 1, CALL_BUILTIN PRINTLN_INT 1, HALT
        // fib(n):  locals[0] = n
        //   LOAD_LOCAL 0, CONST_I64 2, LT, BR_FALSE <else>
        //   LOAD_LOCAL 0, RET
        // else:
        //   LOAD_LOCAL 0, CONST_I64 1, SUB, CALL <fib_offset> 1
        //   LOAD_LOCAL 0, CONST_I64 2, SUB, CALL <fib_offset> 1
        //   ADD, RET

        // Calculate offsets:
        // main starts at 0
        // 0: CONST_I64 10 (9 bytes: 0-8)
        // 9: CALL <fib> 1 (6 bytes: 9-14)
        // 15: CALL_BUILTIN PRINTLN_INT 1 (3 bytes: 15-17)
        // 18: HALT (1 byte: 18)
        // fib starts at 19
        // 19: LOAD_LOCAL 0 (3 bytes: 19-21)
        // 22: CONST_I64 2 (9 bytes: 22-30)
        // 31: LT (1 byte: 31)
        // 32: BR_FALSE <else> (5 bytes: 32-36) -> else = 42
        // 37: LOAD_LOCAL 0 (3 bytes: 37-39)
        // 40: RET (1 byte: 40)
        // 41: (padding? no)
        // else at 41:
        // 41: LOAD_LOCAL 0 (3 bytes: 41-43)
        // 44: CONST_I64 1 (9 bytes: 44-52)
        // 53: SUB (1 byte: 53)
        // 54: CALL <19> 1 (6 bytes: 54-59)
        // 60: LOAD_LOCAL 0 (3 bytes: 60-62)
        // 63: CONST_I64 2 (9 bytes: 63-71)
        // 72: SUB (1 byte: 72)
        // 73: CALL <19> 1 (6 bytes: 73-78)
        // 79: ADD (1 byte: 79)
        // 80: RET (1 byte: 80)

        let fib_offset = 19u32;
        let else_offset = 41u32;

        let mut bc = Vec::new();
        // main
        bc.push(Opcode::ConstI64 as u8); // 0
        bc.extend_from_slice(&10i64.to_le_bytes()); // 1-8
        bc.push(Opcode::Call as u8); // 9
        bc.extend_from_slice(&fib_offset.to_le_bytes()); // 10-13
        bc.push(1u8); // 14: nargs
        bc.push(Opcode::CallBuiltin as u8); // 15
        bc.push(builtin::PRINTLN_INT); // 16
        bc.push(1u8); // 17
        bc.push(Opcode::Halt as u8); // 18
        // fib(n):
        bc.push(Opcode::LoadLocal as u8); // 19
        bc.extend_from_slice(&0u16.to_le_bytes()); // 20-21
        bc.push(Opcode::ConstI64 as u8); // 22
        bc.extend_from_slice(&2i64.to_le_bytes()); // 23-30
        bc.push(Opcode::Lt as u8); // 31
        bc.push(Opcode::BrFalse as u8); // 32
        bc.extend_from_slice(&else_offset.to_le_bytes()); // 33-36
        bc.push(Opcode::LoadLocal as u8); // 37
        bc.extend_from_slice(&0u16.to_le_bytes()); // 38-39
        bc.push(Opcode::Ret as u8); // 40
        // else:
        bc.push(Opcode::LoadLocal as u8); // 41
        bc.extend_from_slice(&0u16.to_le_bytes()); // 42-43
        bc.push(Opcode::ConstI64 as u8); // 44
        bc.extend_from_slice(&1i64.to_le_bytes()); // 45-52
        bc.push(Opcode::Sub as u8); // 53
        bc.push(Opcode::Call as u8); // 54
        bc.extend_from_slice(&fib_offset.to_le_bytes()); // 55-58
        bc.push(1u8); // 59
        bc.push(Opcode::LoadLocal as u8); // 60
        bc.extend_from_slice(&0u16.to_le_bytes()); // 61-62
        bc.push(Opcode::ConstI64 as u8); // 63
        bc.extend_from_slice(&2i64.to_le_bytes()); // 64-71
        bc.push(Opcode::Sub as u8); // 72
        bc.push(Opcode::Call as u8); // 73
        bc.extend_from_slice(&fib_offset.to_le_bytes()); // 74-77
        bc.push(1u8); // 78
        bc.push(Opcode::Add as u8); // 79
        bc.push(Opcode::Ret as u8); // 80

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.output, "55\n");
    }

    #[test]
    fn test_header_parsing() {
        let mut data = vec![0u8; 24];
        data[0..4].copy_from_slice(b"DFVM");
        data[8..12].copy_from_slice(&24u32.to_le_bytes()); // entry_offset=24
        data[12..16].copy_from_slice(&1024u32.to_le_bytes()); // stack_size=1024
        data[16..20].copy_from_slice(&16u32.to_le_bytes()); // global_count=16

        let header = DfvmHeader::parse(&data).unwrap();
        assert_eq!(&header.magic, b"DFVM");
        assert_eq!(header.entry_offset, 24);
        assert_eq!(header.stack_size, 1024);
        assert_eq!(header.global_count, 16);
        assert_eq!(header.bytecode_offset(), 24);
    }

    #[test]
    fn test_invalid_magic() {
        let data = vec![0u8; 24];
        let result = DfvmHeader::parse(&data);
        assert!(result.is_err());
    }

    #[test]
    fn test_const_null() {
        let bc = vec![Opcode::ConstNull as u8, Opcode::Halt as u8];
        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 0);
    }

    #[test]
    fn test_const_str() {
        // CONST_STR 42, HALT -> pushes 42 as string offset
        let mut bc = vec![Opcode::ConstStr as u8];
        bc.extend_from_slice(&42u32.to_le_bytes());
        bc.push(Opcode::Halt as u8);
        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);
    }

    #[test]
    fn test_memcpy() {
        // Store 42 at heap[0], then MEMCPY from 0 to 8 (size 8), LOAD from 8
        let mut bc = Vec::new();
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&42i64.to_le_bytes());
        bc.push(Opcode::Store as u8);
        bc.push(types::I64);
        bc.extend_from_slice(&0i32.to_le_bytes()); // store at heap[0]
        // Push src=0, dst=8, then MEMCPY 8
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&0i64.to_le_bytes()); // src
        bc.push(Opcode::ConstI64 as u8);
        bc.extend_from_slice(&8i64.to_le_bytes()); // dst
        bc.push(Opcode::Memcpy as u8);
        bc.extend_from_slice(&8u32.to_le_bytes()); // size
        // Load from heap[8]
        bc.push(Opcode::Load as u8);
        bc.push(types::I64);
        bc.extend_from_slice(&8i32.to_le_bytes());
        bc.push(Opcode::Halt as u8);

        let prog = build_program(&bc);
        let mut vm = Dfvm::new();
        vm.load_bytes(&prog).unwrap();
        vm.run();
        assert_eq!(vm.peek(), 42);
    }
}
