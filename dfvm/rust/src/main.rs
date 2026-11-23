//! DFVM CLI — Data Flow Virtual Machine bytecode interpreter.
//!
//! Usage:  dfvm <program.dfvm>
//!
//! Loads and executes a `.dfvm` bytecode file.

use std::env;
use std::process;

use dfvm::Dfvm;

fn main() {
    let args: Vec<String> = env::args().collect();

    if args.len() < 2 {
        eprintln!("Usage: {} <program.dfvm>", args[0]);
        process::exit(1);
    }

    let path = &args[1];
    let mut vm = Dfvm::new();

    if let Err(e) = vm.load_file(path) {
        eprintln!("{}", e);
        process::exit(1);
    }

    vm.run();

    // Exit with the top-of-stack value as the exit code (if non-negative
    // and fits in u8), otherwise 0.
    let exit_code = vm.peek();
    if exit_code >= 0 && exit_code <= 255 {
        process::exit(exit_code as i32);
    }
}
