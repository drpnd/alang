//! DFVM — Data Flow Virtual Machine interpreter for alang bytecode.
//!
//! This crate provides a portable bytecode interpreter that executes
//! `.dfvm` files produced by the alang compiler. It is the Rust
//! implementation (Phase 5) of the DFVM specification.
//!
//! ## Quick start
//!
//! ```no_run
//! use dfvm::Dfvm;
//!
//! let mut vm = Dfvm::new();
//! vm.load_file("program.dfvm").unwrap();
//! vm.run();
//! ```
//!
//! Or from raw bytes:
//!
//! ```
//! use dfvm::Dfvm;
//!
//! // Minimal program: HALT
//! let mut bytes = vec![0u8; 24];
//! bytes[0..4].copy_from_slice(b"DFVM");
//! // header_size = 24 (u64 LE at offset 8)
//! bytes[8] = 24;
//! // Bytecode: HALT (0xFF)
//! bytes.push(0xFF);
//!
//! let mut vm = Dfvm::new();
//! vm.load_bytes(&bytes).unwrap();
//! vm.run();
//! ```

pub mod dfvm;

pub use dfvm::{Dfvm, DfvmError, DfvmHeader, DfvmState, Opcode};
