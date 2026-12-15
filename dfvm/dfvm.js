/**
 * dfvm.js — JavaScript wrapper for the DFVM WebAssembly module
 *
 * This is the older interpreter for bytecode, with a part of the
 * instructions.  web/dfvm.js compiles programs in the page and runs them
 * as WebAssembly.
 *
 * Usage:
 *   const dfvm = await DFVM.create();
 *   await dfvm.loadFile("program.dfvm");
 *   dfvm.run();
 *
 * Or in Node.js:
 *   const dfvm = await DFVM.create();
 *   const fs = require('fs');
 *   const data = fs.readFileSync("program.dfvm");
 *   dfvm.loadBytes(data);
 *   dfvm.run();
 */

const DFVM = {
    async create() {
        // Load and instantiate the WASM module
        const response = await fetch('dfvm.wasm');
        const wasmBytes = await response.arrayBuffer();

        const memory = new WebAssembly.Memory({ initial: 64 });

        const importObject = {
            env: {
                memory: memory,
                print_int: (val, newline) => {
                    if (newline) {
                        console.log(val);
                    } else {
                        process.stdout.write(String(val));
                    }
                },
                fd_write: (fd, bufPtr, count) => {
                    // Write from linear memory to fd
                    const bytes = new Uint8Array(memory.buffer, bufPtr, count);
                    if (fd === 1) {
                        process.stdout.write(bytes);
                    } else if (fd === 2) {
                        process.stderr.write(bytes);
                    }
                    return count;
                }
            }
        };

        const { instance } = await WebAssembly.instantiate(wasmBytes, importObject);
        const exports = instance.exports;

        return {
            memory: memory,
            instance: instance,

            /** Load bytecode bytes into VM memory */
            loadBytes(bytes) {
                // Skip 24-byte header, load bytecode at BC_BASE
                const bc = bytes.slice(24);
                const view = new Uint8Array(memory.buffer, 0, bc.length);
                view.set(bc);
                exports.dfvm_init();
                exports.dfvm_load(0, bc.length);
            },

            /** Load and parse a .dfvm file */
            async loadFile(path) {
                const response = await fetch(path);
                const buf = await response.arrayBuffer();
                this.loadBytes(new Uint8Array(buf));
            },

            /** Run the VM */
            run() {
                exports.dfvm_run();
            }
        };
    }
};

// Node.js CLI entry point
if (typeof process !== 'undefined' && process.argv) {
    (async () => {
        if (process.argv.length < 3) {
            console.error('Usage: node dfvm.js program.dfvm');
            process.exit(1);
        }
        const fs = require('fs');
        const dfvm = await DFVM.create();
        const data = fs.readFileSync(process.argv[2]);
        dfvm.loadBytes(new Uint8Array(data));
        dfvm.run();
    })();
}

// Browser export
if (typeof module !== 'undefined') {
    module.exports = DFVM;
}
