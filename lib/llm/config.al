// The LLM library (lib/llm): the config.json of a model.
//
//   cfg_load(model)          read the config.json next to the model's
//                            file; 1 when it is there
//   cfg_int(name, d)         a number of the text model's settings, d
//   cfg_f64(name, d)         when it is missing or null
//   cfg_bool(name, d)        1 for true, 0 for false
//   cfg_is(name, text)       1 when the setting is that text
//   cfg_node(name)           its node of the tape, or -1
//   cfg_list_is(name, i, t)  1 when item i of the list is the text t
//   cfg_list_len(name)       the items of a list, 0 when it is none
//
// The settings of the text model are the members of "text_config" when
// the file has one (a model with images or sound), else of the file
// itself.  A setting that the text model does not have is looked for in
// the file itself too (cfg_top_*: always there).

import "lib/json.al"

let g_cfg: [u8]             // the text of config.json
let g_cfg_tape: [i64]
let g_cfg_text: i64 = -1 // the node of the text model's settings
let g_cfg_on: i64 = 0       // 1 when a config.json was read

// The path of the file name next to the file path (a C string): new
// memory.
fn path_next_to(path: i64, name: string) (r: [u8]) {
    let mv: [u8] = cs(path)
    let sl: i64 = mv.len
    while sl > 0 && mv[sl - 1] != '/' {
        mut sl = sl - 1
    }
    let nv: [u8] = cs(name)
    let p: [u8] = make([u8], sl + nv.len + 1)
    let e: i64 = mem_copy(p, mv[..sl])
    mut e = mem_copy(p[sl..], nv)
    mut r = p[..sl + nv.len]
}

// The bytes of the file path (a C string), in new memory; none (length
// 0) when it cannot be read.
fn file_bytes(path: i64) (r: [u8]) {
    mut r = make([u8], 0)
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        let size: i64 = __os_seek(fd, 0, 2)
        let e: i64 = __os_seek(fd, 0, 0)
        if size > 0 {
            let b: [u8] = make([u8], size + 1)
            let got: i64 = 0
            let n: i64 = 1
            while got < size && n > 0 {
                mut n = __os_read(fd, b.ptr + got, size - got)
                if n > 0 {
                    mut got = got + n
                }
            }
            mut r = b[..got]
        }
        mut e = __os_close(fd)
    }
}

// The settings of a model from the text of a config.json (a GGUF file's,
// gguf.al): 1.  The program stops when it is no JSON.
fn cfg_load_text(t: [u8]) (r: i64) {
    mut g_cfg = t
    mut g_cfg_tape = make([i64], json_tape_words(g_cfg.len))
    if json_parse(g_cfg, g_cfg_tape) < 1 {
        mut r = fail("the settings of the GGUF file did not become JSON")
    }
    mut g_cfg_text = json_member(g_cfg, g_cfg_tape, 0, "text_config")
    if g_cfg_text < 0 || json_kind(g_cfg_tape, g_cfg_text) != JSON_OBJECT {
        mut g_cfg_text = 0
    }
    mut g_cfg_on = 1
    mut r = 1
}

// Read the config.json next to the model's file: 1 when it is there.
// The program stops when it is there and is no JSON.
fn cfg_load(model: i64) (r: i64) {
    mut r = 0
    mut g_cfg_on = 0
    let p: [u8] = path_next_to(model, "config.json")
    mut g_cfg = file_bytes(st_file(i64(p.ptr)))
    if g_cfg.len > 0 {
        mut g_cfg_tape = make([i64], json_tape_words(g_cfg.len))
        if json_parse(g_cfg, g_cfg_tape) < 1 {
            mut r = fail_about(p.ptr, ": not JSON")
        }
        mut g_cfg_text = json_member(g_cfg, g_cfg_tape, 0, "text_config")
        if g_cfg_text < 0 || json_kind(g_cfg_tape, g_cfg_text) != JSON_OBJECT {
            mut g_cfg_text = 0
        }
        mut g_cfg_on = 1
        mut r = 1
    }
}

// The node of the setting name: of the text model, else of the file
// itself; -1 when neither has it, or has null.
fn cfg_node(name: string) (r: i64) {
    mut r = -1
    if g_cfg_on == 1 {
        mut r = json_member(g_cfg, g_cfg_tape, g_cfg_text, name)
        if r < 0 && g_cfg_text != 0 {
            mut r = json_member(g_cfg, g_cfg_tape, 0, name)
        }
        if r >= 0 && json_kind(g_cfg_tape, r) == JSON_NULL {
            mut r = -1
        }
    }
}

// The node of the setting name of the file itself, or -1.
fn cfg_top_node(name: string) (r: i64) {
    mut r = -1
    if g_cfg_on == 1 {
        mut r = json_member(g_cfg, g_cfg_tape, 0, name)
        if r >= 0 && json_kind(g_cfg_tape, r) == JSON_NULL {
            mut r = -1
        }
    }
}

fn cfg_has(name: string) (r: i64) {
    mut r = 0
    if cfg_node(name) >= 0 {
        mut r = 1
    }
}

fn cfg_int(name: string, d: i64) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = d
    if n >= 0 && json_kind(g_cfg_tape, n) == JSON_NUMBER {
        mut r = json_int(g_cfg, g_cfg_tape, n)
    }
}

fn cfg_f64(name: string, d: f64) (r: f64) {
    let n: i64 = cfg_node(name)
    mut r = d
    if n >= 0 && json_kind(g_cfg_tape, n) == JSON_NUMBER {
        mut r = json_f64(g_cfg, g_cfg_tape, n)
    }
}

fn cfg_bool(name: string, d: i64) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = d
    if n >= 0 {
        let b: i64 = json_bool(g_cfg_tape, n)
        if b >= 0 {
            mut r = b
        }
    }
}

fn cfg_is(name: string, text: string) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = 0
    if n >= 0 {
        mut r = json_str_is(g_cfg, g_cfg_tape, n, text)
    }
}

// 1 when the setting name of the file itself is the text.
fn cfg_top_is(name: string, text: string) (r: i64) {
    let n: i64 = cfg_top_node(name)
    mut r = 0
    if n >= 0 {
        mut r = json_str_is(g_cfg, g_cfg_tape, n, text)
    }
}

fn cfg_list_len(name: string) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = 0
    if n >= 0 && json_kind(g_cfg_tape, n) == JSON_ARRAY {
        mut r = json_count(g_cfg_tape, n)
    }
}

// 1 when item i of the list name is the text.
fn cfg_list_is(name: string, i: i64, text: string) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = 0
    if n >= 0 {
        let it: i64 = json_item(g_cfg_tape, n, i)
        if it >= 0 {
            mut r = json_str_is(g_cfg, g_cfg_tape, it, text)
        }
    }
}

// The number named key in the object that is the member named member of
// the setting name ("rope_parameters" . "full_attention" . "rope_theta");
// with member "" the number named key in the setting itself; d when it
// is not there.
fn cfg_sub_f64(name: string, member: string, key: string, d: f64) (r: f64) {
    let n: i64 = cfg_node(name)
    mut r = d
    if n >= 0 {
        if __byte_load(member, 0) != 0 {
            mut n = json_member(g_cfg, g_cfg_tape, n, member)
        }
        if n >= 0 {
            let v: i64 = json_member(g_cfg, g_cfg_tape, n, key)
            if v >= 0 && json_kind(g_cfg_tape, v) == JSON_NUMBER {
                mut r = json_f64(g_cfg, g_cfg_tape, v)
            }
        }
    }
}

// 1 when the text named key in the member of the setting (as
// cfg_sub_f64) is the text.
fn cfg_sub_is(name: string, member: string, key: string, text: string) (r: i64) {
    let n: i64 = cfg_node(name)
    mut r = 0
    if n >= 0 {
        if __byte_load(member, 0) != 0 {
            mut n = json_member(g_cfg, g_cfg_tape, n, member)
        }
        if n >= 0 {
            let v: i64 = json_member(g_cfg, g_cfg_tape, n, key)
            if v >= 0 {
                mut r = json_str_is(g_cfg, g_cfg_tape, v, text)
            }
        }
    }
}
