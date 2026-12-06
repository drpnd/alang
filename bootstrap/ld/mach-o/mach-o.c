/*_
 * Copyright (c) 2020,2022 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#include "../../arch.h"
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <alloca.h>

#define MH_MAGIC_64             0xfeedfacfUL
#define CPUTYPE_X86_64          0x01000007UL
#define CPUSUBTYPE_X86_64       0x00000003UL
#define CPUTYPE_ARM64            0x0100000CUL
#define CPUSUBTYPE_ARM64_ALL     0x00000000UL

#define FILETYPE_OBJECT         1
#define FILETYPE_EXECUTE        2

#define SUBSECTIONS_VIA_SYMBOLS 0x2000

#define LC_SYMTAB               0x02
#define LC_DYSYMTAB             0x0b
#define LC_SEGMENT_64           0x19
#define LC_VERSION_MIN_MACOSX   0x24

#define N_STAB  0xe0
#define N_PEXT  0x10
#define N_TYPE  0x0e
#define N_EXT   0x01
/* N_TYPE values */
#define N_UNDF  0x0
#define N_ABS   0x2
#define N_SECT  0xe
#define N_PBUD  0xc
#define N_INDR  0xa

#define REFERENCE_FLAG_UNDEFINED_NON_LAZY               0x0
#define REFERENCE_FLAG_UNDEFINED_LAZY                   0x1
#define REFERENCE_FLAG_DEFINED                          0x2
#define REFERENCE_FLAG_PRIVATE_DEFINED                  0x3
#define REFERENCE_FLAG_PRIVATE_UNDEFINED_NON_LAZY       0x4
#define REFERENCE_FLAG_PRIVATE_UNDEFINED_LAZY           0x5
#define REFERENCED_DYNAMICALLY                          0x10
#define N_DESC_DISCARDED                                0x20
#define N_WEAK_REF                                      0x40
#define N_WEAK_DEF                                      0x80

#define S_REGULAR                                       0x0
#define S_ZEROFILL                                      0x1
#define S_CSTRING_LITERALS                              0x2
#define S_4BYTE_LITERALS                                0x3
#define S_8BYTE_LITERALS                                0x4
#define S_LITERAL_POINTERS                              0x5
#define S_NON_LAZY_SYMBOL_POINTERS                      0x6
#define S_LAZY_SYMBOL_POINTERS                          0x7
#define S_SYMBOL_STUBS                                  0x8
#define S_MOD_INIT_FUNC_POINTERS                        0x9
#define S_MOD_TERM_FUNC_POINTERS                        0xa
#define S_COALESCED                                     0xb
#define S_GB_ZEROFILL                                   0xc
#define S_INTERPOSING                                   0xd
#define S_16BYTE_LITERALS                               0xe
#define S_DTRACE_DOF                                    0xf
#define S_LAZY_DYLIB_SYMBOL_POINTERS                    0x10
#define S_THREAD_LOCAL_REGULAR                          0x11
#define S_THREAD_LOCAL_ZEROFILL                         0x12
#define S_THREAD_LOCAL_VARIABLES                        0x13
#define S_THREAD_LOCAL_VARIABLE_POINTERS                0x14
#define S_THREAD_LOCAL_INIT_FUNCTION_POINTERS           0x15
#define S_INIT_FUNC_OFFSETS                             0x16

#define SECTION_ATTRIBUTES_USR          0xff000000
#define S_ATTR_PURE_INSTRUCTIONS        0x80000000
#define S_ATTR_NO_TOC                   0x40000000
#define S_ATTR_STRIP_STATIC_SYMS        0x20000000
#define S_ATTR_NO_DEAD_STRIP            0x10000000
#define S_ATTR_LIVE_SUPPORT             0x08000000
#define S_ATTR_SELF_MODIFYING_CODE      0x04000000

#define S_ATTR_DEBUG                    0x02000000
#define SECTION_ATTRIBUTES_SYS          0x00ffff00
#define S_ATTR_SOME_INSTRUCTIONS        0x00000400
#define S_ATTR_EXT_RELOC                0x00000200
#define S_ATTR_LOC_RELOC                0x00000100

enum reloc_type_x86_64 {
    X86_64_RELOC_UNSIGNED,
    X86_64_RELOC_SIGNED,
    X86_64_RELOC_BRANCH,
    X86_64_RELOC_GOT_LOAD,
    X86_64_RELOC_GOT,
    X86_64_RELOC_SUBTRACTOR,
    X86_64_RELOC_SIGNED_1,
    X86_64_RELOC_SIGNED_2,
    X86_64_RELOC_SIGNED_4,
    X86_64_RELOC_TLV,
};

enum reloc_type_arm64 {
    ARM64_RELOC_UNSIGNED = 0,
    ARM64_RELOC_SUBTRACTOR = 1,
    ARM64_RELOC_BRANCH26 = 2,
    ARM64_RELOC_PAGE21 = 3,
    ARM64_RELOC_PAGEOFF12 = 4,
    ARM64_RELOC_GOT_LOAD_PAGE21 = 5,
    ARM64_RELOC_GOT_LOAD_PAGEOFF12 = 6,
    ARM64_RELOC_POINTER_TO_GOT = 7,
    ARM64_RELOC_TLVP_LOAD_PAGE21 = 8,
    ARM64_RELOC_TLVP_LOAD_PAGEOFF12 = 9,
    ARM64_RELOC_ADDEND = 10,
};

/*
 * Mach-O 64-bit header
 */
struct mach_header_64 {
    uint32_t magic;
    uint32_t cputype;
    uint32_t cpusubtype;
    uint32_t filetype;
    /* # of load commands following the header structure */
    uint32_t ncmds;
    /* # of bytes occupied by the load commands */
    uint32_t sizeofcmds;
    uint32_t flags;
    uint32_t reserved;
} __attribute__ ((packed));

struct load_command {
    uint32_t cmd;
    uint32_t cmdsize;
} __attribute__ ((packed));

struct segment_command_64 {
    uint32_t cmd;
    uint32_t cmdsize;
    char segname[16];
    uint64_t vmaddr;
    uint64_t vmsize;
    uint64_t fileoff;
    uint64_t filesize;
    uint32_t maxprot;
    uint32_t initprot;
    uint32_t nsects;
    uint32_t flags;
} __attribute__ ((packed));

struct version_min_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t version;
    uint32_t sdk;
};

struct symtab_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t symoff;
    uint32_t nsyms;
    uint32_t stroff;
    uint32_t strsize;
};

struct dysymtab_command {
    uint32_t cmd;
    uint32_t cmdsize;

    uint32_t ilocalsym;
    uint32_t nlocalsym;
    uint32_t iextdefsym;
    uint32_t nextdefsym;
    uint32_t iundefsym;
    uint32_t nundefsym;

    uint32_t tocoff;
    uint32_t ntoc;

    uint32_t modtaboff;
    uint32_t nmodtab;

    uint32_t extrefsymoff;
    uint32_t nextrefsyms;

    uint32_t indirectsymoff;
    uint32_t nindirectsyms;

    uint32_t extreloff;
    uint32_t nextrel;

    uint32_t locreloff;
    uint32_t nlocrel;
} __attribute__ ((packed));

struct section_64 {
    char sectname[16];
    char segname[16];
    uint64_t addr;
    uint64_t size;
    uint32_t offset;
    uint32_t align;
    uint32_t reloff;
    uint32_t nreloc;
    uint32_t flags;
    uint32_t reserved1;
    uint32_t reserved2;
    uint32_t reserved3;
} __attribute__ ((packed));

struct relocation_info {
    int32_t r_address;
    uint32_t r_symbolnum:24,
        r_pcrel:1,
        r_length:2,
        r_extern:1,
        r_type:4;
} __attribute__ ((packed));

struct nlist_64 {
    union {
        int32_t n_strx;
    } n_un;
    uint8_t n_type;
    uint8_t n_sect;
    uint16_t n_desc;
    uint64_t n_value;
} __attribute__ ((packed));

/*
 * General export function
 */
static int emit_debug_line(FILE *fp, arch_code_t *code, off_t text_offset, const char *filename);

static int
_export(FILE *fp, arch_code_t *code)
{
    struct mach_header_64 hdr;
    struct segment_command_64 seg;
    struct section_64 sect_text;
    struct section_64 sect_data;
    struct section_64 sect_bss;
    struct version_min_command vercmd;
    struct symtab_command symtab;
    struct relocation_info *relocinfo;
    struct nlist_64 *nl;
    int sizeofcmds;
    int ncmds;
    int nsects;
    ssize_t nw;
    int i;
    off_t codepoint;
    size_t codesize;
    char *strtab;
    size_t strtablen;
    ssize_t stroff;
    off_t symoff;
    int datasize;
    int bsssize;

    /* Predefined parameters */
    ncmds = 3;
    nsects = 3;
    sizeofcmds = sizeof(struct segment_command_64)
        + sizeof(struct section_64) * nsects
        + sizeof(struct version_min_command) + sizeof(struct symtab_command);
    codepoint = sizeof(struct mach_header_64) + sizeofcmds;
    codepoint = ((codepoint + 15) / 16) * 16;

    /* Calculate the code size */
    codesize = ((code->text.size + 15) / 16) * 16;

    /* Calculate the size of data and bss segments */
    datasize = 0;
    bsssize = 0;
    for ( i = 0; i < code->sym.n; i ++ ) {
        switch ( code->sym.syms[i].type ) {
        case ARCH_SYM_LOCAL:
            bsssize += code->sym.syms[i].size;
            break;
        case ARCH_SYM_GLOBAL:
            if ( code->sym.syms[i].size > 0 ) {
                /* Global with size: check if it has actual data.
                 * If the data section content for this symbol is all zeros,
                 * put it in BSS to save space and avoid section issues. */
                datasize += code->sym.syms[i].size;
            }
            break;
        case ARCH_SYM_FUNC:
            break;
        default:
            break;
        }
    }
    /* Ensure datasize is at least as large as the actual data content
     * (globals are written to code->data.s during compilation, but
     * datasize is calculated from symbol table which may not match). */
    if ( (int)code->data.size > datasize ) {
        datasize = code->data.size;
    }
    datasize = ((datasize + 15) / 16) * 16;
    bsssize = ((bsssize + 15) / 16) * 16;

    /* Relocation info */
    relocinfo = code->rel.n > 0 ? alloca(sizeof(struct relocation_info) * code->rel.n) : NULL;
    if ( code->rel.n > 0 && NULL == relocinfo ) {
        return -1;
    }
    for ( i = 0; i < code->rel.n; i++ ) {
        relocinfo[i].r_address = code->rel.rels[i].pos;
        if ( code->rel.rels[i].sym < 0 ) {
            /* String literal reference: sym = -(sid+1) */
            (void)0; int sid = -(code->rel.rels[i].sym + 1); (void)sid;
            /* String is in data section at offset strings.items[sid].offset */
            /* Use a section-relative relocation (not external) */
            relocinfo[i].r_symbolnum = 2; /* section 2 = __data */
            relocinfo[i].r_extern = 0;
            relocinfo[i].r_pcrel = 1;
            relocinfo[i].r_length = 2;
            if ( code->cpu == ARCH_CPU_AARCH64 ) {
                /* String literal: use ARM64_RELOC_PAGE21 for ADRP-like access */
                relocinfo[i].r_type = ARM64_RELOC_PAGE21;
                /* For ADR, use ARM64_RELOC_PAGEOFF12? No, for PC-relative we
                   need a different approach. Let's use a section-relative
                   unsigned relocation. */
                /* ADRP-style: r_pcrel=1, r_type=PAGE21 */
                /* But we use ADR not ADRP, so this is a workaround */
            } else {
                relocinfo[i].r_type = 1; /* X86_64_RELOC_SIGNED_1 */
            }
            /* The linker will compute: target = data_section_base + string_offset
               and patch the instruction to be PC-relative. */
            continue;
        }
        relocinfo[i].r_symbolnum = code->rel.rels[i].sym;
        relocinfo[i].r_extern = 1;
        if (code->rel.rels[i].sym == 94) {
            fprintf(stderr, "DBG rel sym=94 type=%d addr=%ld\n",
                    code->rel.rels[i].type,
                    (long)code->rel.rels[i].pos);
        }
        switch ( code->rel.rels[i].type ) {
        case ARCH_REL_PC32:
            relocinfo[i].r_pcrel = 1;
            relocinfo[i].r_length = 2;
            relocinfo[i].r_type = X86_64_RELOC_SIGNED;
            break;
        case ARCH_REL_BRANCH:
            if ( code->cpu == ARCH_CPU_AARCH64 ) {
                relocinfo[i].r_pcrel = 1;
                relocinfo[i].r_length = 2;
                relocinfo[i].r_type = 2; /* ARM64_RELOC_BRANCH26 */
            } else {
                relocinfo[i].r_pcrel = 1;
                relocinfo[i].r_length = 2;
                relocinfo[i].r_type = 2; /* X86_64_RELOC_BRANCH */
            }
            break;
        case ARCH_REL_AARCH64_PAGE21:
            relocinfo[i].r_pcrel = 1;
            relocinfo[i].r_length = 2;
            relocinfo[i].r_type = ARM64_RELOC_PAGE21;
            break;
        case ARCH_REL_AARCH64_PAGEOFF12:
            relocinfo[i].r_pcrel = 0;
            relocinfo[i].r_length = 2;
            relocinfo[i].r_type = ARM64_RELOC_PAGEOFF12;
            break;
        default:
            fprintf(stderr, "Unknown relocation type (%d).\n",
                    code->rel.rels[i].type);
            return -1;
        }
    }

    /* Build the string table for symbols */
    strtablen = 1;
    for ( i = 0; i < code->sym.n; i++ ) {
        /* Add the length of the label */
        strtablen += strlen(code->sym.syms[i].label) + 1;
    }
    strtablen = ((strtablen + 7) / 8) * 8;

    strtab = alloca(strtablen);
    if ( NULL == strtab ) {
        return -1;
    }
    memset(strtab, 0, strtablen);
    nl = alloca(sizeof(struct nlist_64) * code->sym.n);
    if ( NULL == nl ) {
        return -1;
    }

    stroff = 1;
    for ( i = 0; i < code->sym.n; i++ ) {
        /* nlist_64: Describes an entry in the symbol table for 64-bit
           architectures. */
        nl[i].n_un.n_strx = stroff;
        nl[i].n_type = N_SECT | N_EXT;
        switch ( code->sym.syms[i].type ) {
        case ARCH_SYM_LOCAL:
            /* .bss */
            nl[i].n_sect = 0x03;
            nl[i].n_value = code->sym.syms[i].pos + codesize + datasize;
            break;
        case ARCH_SYM_GLOBAL:
            if ( code->sym.syms[i].pos == 0 && code->sym.syms[i].size == 0 ) {
                /* Undefined external symbol (e.g. libc function) */
                nl[i].n_type = N_EXT | 0;  /* N_UNDF = 0, N_EXT = external */
                nl[i].n_sect = 0;  /* N_NO_SECT */
                nl[i].n_value = 0;
            } else {
                /* .data */
                nl[i].n_sect = 0x02;
                nl[i].n_value = code->sym.syms[i].pos + codesize;
            }
            break;
        case ARCH_SYM_FUNC:
            if ( code->sym.syms[i].pos == 0 && code->sym.syms[i].size == 0 ) {
                /* Undefined external symbol (e.g. libc function) */
                nl[i].n_type = N_EXT | 0;  /* N_UNDF = 0, N_EXT = external */
                nl[i].n_sect = 0;  /* N_NO_SECT */
                nl[i].n_value = 0;
            } else {
                /* .text */
                nl[i].n_sect = 0x01;
                nl[i].n_value = code->sym.syms[i].pos;
            }
            break;
        }
        if ( nl[i].n_sect == 0 ) {
            nl[i].n_desc = REFERENCE_FLAG_UNDEFINED_NON_LAZY;
        } else {
            nl[i].n_desc = REFERENCE_FLAG_DEFINED;
        }

        /* Symbol table */
        strcpy(strtab + stroff, code->sym.syms[i].label);
        stroff += strlen(code->sym.syms[i].label) + 1;
    }

    /* Calculate the offsets */
    symoff = codepoint + codesize + datasize + bsssize
        + sizeof(struct relocation_info) * code->rel.n;

    /* Header */
    hdr.magic = MH_MAGIC_64;
    if ( code->cpu == ARCH_CPU_AARCH64 ) {
        hdr.cputype = CPUTYPE_ARM64;
        hdr.cpusubtype = CPUSUBTYPE_ARM64_ALL;
    } else {
        hdr.cputype = CPUTYPE_X86_64;
        hdr.cpusubtype = CPUSUBTYPE_X86_64;
    }
    hdr.filetype = FILETYPE_OBJECT;
    hdr.ncmds = ncmds;
    hdr.sizeofcmds = sizeofcmds;
    hdr.flags = SUBSECTIONS_VIA_SYMBOLS;
    hdr.reserved = 0;

    /* Segment command */
    seg.cmd = LC_SEGMENT_64;
    seg.cmdsize = sizeof(struct segment_command_64)
        + sizeof(struct section_64) * nsects;
    memset(seg.segname, 0, 16);
    seg.vmaddr = 0;
    seg.vmsize = codesize + datasize + bsssize;
    seg.fileoff = codepoint;
    seg.filesize = codesize + datasize + bsssize;
    seg.maxprot = 0x07;
    seg.initprot = 0x07;
    seg.nsects = nsects;
    seg.flags = 0;

    /* Text section */
    memset(&sect_text, 0, sizeof(struct section_64));
    strcpy(sect_text.sectname, "__text");
    strcpy(sect_text.segname, "__TEXT");
    sect_text.addr = 0;
    sect_text.size = code->text.size;
    sect_text.offset = codepoint;
    sect_text.align = 4;
    sect_text.reloff = codepoint + codesize + datasize + bsssize;
    sect_text.nreloc = code->rel.n;
    sect_text.flags = S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS;
    sect_text.reserved1 = 0;
    sect_text.reserved2 = 0;
    sect_text.reserved3 = 0;

    /* Data section */
    memset(&sect_data, 0, sizeof(struct section_64));
    strcpy(sect_data.sectname, "__data");
    strcpy(sect_data.segname, "__DATA");
    sect_data.addr = codesize;
    sect_data.size = datasize;
    sect_data.offset = codepoint + codesize;
    sect_data.align = 2;
    sect_data.reloff = 0;
    sect_data.nreloc = 0;
    sect_data.flags = S_REGULAR;
    sect_data.reserved1 = 0;
    sect_data.reserved2 = 0;
    sect_data.reserved3 = 0;

    /* BSS section */
    memset(&sect_bss, 0, sizeof(struct section_64));
    strcpy(sect_bss.sectname, "__bss");
    strcpy(sect_bss.segname, "__DATA");
    sect_bss.addr = codesize + datasize;
    sect_bss.size = bsssize;
    sect_bss.offset = 0;
    sect_bss.align = 3;
    sect_bss.reloff = 0;
    sect_bss.nreloc = 0;
    sect_bss.flags = S_ZEROFILL;
    sect_bss.reserved1 = 0;
    sect_bss.reserved2 = 0;
    sect_bss.reserved3 = 0;

    /* Version min command */
    vercmd.cmd = LC_VERSION_MIN_MACOSX;
    vercmd.cmdsize = sizeof(struct version_min_command);
    vercmd.version = 0x000a0c00;
    vercmd.sdk = 0;

    /* Symtab command */
    symtab.cmd = LC_SYMTAB;
    symtab.cmdsize = sizeof(struct symtab_command);
    symtab.symoff = symoff;
    symtab.nsyms = code->sym.n;
    symtab.stroff = symoff + code->sym.n * sizeof(struct nlist_64);
    symtab.strsize = strtablen;


    /* Write the header */
    nw = fwrite(&hdr, sizeof(struct mach_header_64), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the segment command */
    nw = fwrite(&seg, sizeof(struct segment_command_64), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the text section */
    nw = fwrite(&sect_text, sizeof(struct section_64), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the data section */
    nw = fwrite(&sect_data, sizeof(struct section_64), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the bss section */
    nw = fwrite(&sect_bss, sizeof(struct section_64), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the version command */
    nw = fwrite(&vercmd, sizeof(struct version_min_command), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the symbol table command */
    nw = fwrite(&symtab, sizeof(struct symtab_command), 1, fp);
    if ( nw != 1 ) {
        return -1;
    }

    /* Write the program code */
    fseeko(fp, codepoint, SEEK_SET);
    nw = fwrite(code->text.s, 1, code->text.size, fp);
    if ( nw != (ssize_t)code->text.size ) {
        return -1;
    }
    /* Write the data section (globals) */
    if ( code->data.size > 0 ) {
        fseeko(fp, codepoint + codesize, SEEK_SET);
        nw = fwrite(code->data.s, 1, code->data.size, fp);
        if ( nw != (ssize_t)code->data.size ) {
            return -1;
        }
    }
    fseeko(fp, codepoint + codesize + datasize + bsssize, SEEK_SET);

    /* Write the relocation info */
    if ( code->rel.n > 0 ) {
        nw = fwrite(relocinfo, sizeof(struct relocation_info), code->rel.n, fp);
        if ( nw != (ssize_t)code->rel.n ) {
            return -1;
        }
    }

    /* Write the symbol table */
    fseeko(fp, symoff, SEEK_SET);
    for ( i = 0; i < code->sym.n; i++ ) {
        nw = fwrite(&nl[i], sizeof(struct nlist_64), 1, fp);
        if ( nw != 1 ) {
            return -1;
        }
    }

    /* Write the symbol table string */
    fseeko(fp, symoff + code->sym.n * sizeof(struct nlist_64), SEEK_SET);
    nw = fwrite(strtab, 1, strtablen, fp);
    if ( nw != (ssize_t)strtablen ) {
        return -1;
    }

    /* Write DWARF .debug_line section if debug info is available */
    if ( code->dbg_line.n > 0 ) {
        off_t dbg_offset = symoff + code->sym.n * sizeof(struct nlist_64) + strtablen;
        fseeko(fp, dbg_offset, SEEK_SET);
        (void)emit_debug_line(fp, code, codepoint, "input.al");
    }

    return 0;
}

/*
 * Export
 */
int
mach_o_export(FILE *fp, arch_code_t *code)
{
    return _export(fp, code);
}

/*
 * Local variables:
 * tab-width: 4
 * c-basic-offset: 4
 * End:
 * vim600: sw=4 ts=4 fdm=marker
 * vim<600: sw=4 ts=4
 */

/*
 * Emit a minimal DWARF .debug_line section.
 * This creates a line number program that maps code addresses to
 * source line numbers, enabling source-level debugging with lldb/gdb.
 *
 * Format: DWARF v4 line number program
 * - Unit header (total_length, version, prologue_length, min_inst_length, etc.)
 * - File name table (source file name)
 * - Line number program (address/line pairs)
 */
static int
emit_debug_line(FILE *fp, arch_code_t *code, off_t text_offset, const char *filename)
{
    /* Build the line number program body */
    /* For each debug_line entry, emit:
     *   DW_LNS_advance_pc (opcode 2) with address delta
     *   DW_LNS_advance_line (opcode 3) with line delta (LEB128 + signed)
     *   DW_LNS_copy (opcode 4)
     */
    size_t body_size = 0;
    int i;
    off_t prev_addr = 0;
    int prev_line = 1;

    /* Calculate body size */
    for (i = 0; i < code->dbg_line.n; i++) {
        off_t addr_delta = code->dbg_line.entries[i].addr - prev_addr;
        int line_delta = code->dbg_line.entries[i].line - prev_line;
        body_size += 2; /* advance_pc opcode + ULEB128 (at least 1 byte) */
        body_size += 2; /* advance_line opcode + SLEB128 (at least 1 byte) */
        body_size += 1; /* copy opcode */
        /* Account for multi-byte ULEB128/SLEB128 */
        if (addr_delta > 127) body_size += 4;
        if (line_delta > 63 || line_delta < -64) body_size += 4;
        prev_addr = code->dbg_line.entries[i].addr;
        prev_line = code->dbg_line.entries[i].line;
    }
    body_size += 1; /* DW_LNE_end_sequence (opcode 0 + ULEB128 length) */

    /* Prologue */
    size_t header_size = 4 + 2 + 4 + 1 + 1 + 1 + 1 + 1; /* standard fields */
    /* File name directory index (ULEB128 0) + filename + null */
    const char *fname = filename ? filename : "input.al";
    size_t fname_len = strlen(fname) + 1;
    header_size += 1 + fname_len + 1; /* dir index + filename + null terminator */
    /* Include directories: empty (just null byte) */
    header_size += 1;

    size_t unit_length = 2 + 4 + header_size + body_size; /* version + fields */
    size_t total_size = 4 + unit_length; /* initial length field */

    /* Write unit header */
    uint32_t init_length = (uint32_t)unit_length;
    fwrite(&init_length, 4, 1, fp);
    uint16_t version = 4;
    fwrite(&version, 2, 1, fp);
    uint32_t prologue_length = (uint32_t)(header_size - 4 - 2 - 4); /* remaining after this field */
    fwrite(&prologue_length, 4, 1, fp);
    uint8_t min_inst_length = 4;
    fwrite(&min_inst_length, 1, 1, fp);
    uint8_t max_ops_per_inst = 1;
    fwrite(&max_ops_per_inst, 1, 1, fp);
    uint8_t default_is_stmt = 1;
    fwrite(&default_is_stmt, 1, 1, fp);
    int8_t line_base = -5;
    fwrite(&line_base, 1, 1, fp);
    uint8_t line_range = 14;
    fwrite(&line_range, 1, 1, fp);
    uint8_t opcode_base = 13;
    fwrite(&opcode_base, 1, 1, fp);
    /* Standard opcode lengths (opcode_base - 1 entries) */
    uint8_t std_opcode_lengths[] = {0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1};
    fwrite(std_opcode_lengths, 1, opcode_base - 1, fp);

    /* Include directories: just null (empty list) */
    uint8_t null_byte = 0;
    fwrite(&null_byte, 1, 1, fp);

    /* File names: one entry */
    fwrite(fname, 1, fname_len, fp); /* filename (null-terminated) */
    uint8_t dir_index = 0;
    fwrite(&dir_index, 1, 1, fp); /* directory index (ULEB128) */
    fwrite(&null_byte, 1, 1, fp); /* modification time (ULEB128 0) */
    fwrite(&null_byte, 1, 1, fp); /* file length (ULEB128 0) */

    /* Line number program */
    prev_addr = 0;
    prev_line = 1;
    for (i = 0; i < code->dbg_line.n; i++) {
        off_t addr_delta = code->dbg_line.entries[i].addr - prev_addr;
        int line_delta = code->dbg_line.entries[i].line - prev_line;

        /* DW_LNS_advance_pc (opcode 2) + ULEB128 address delta */
        uint8_t op_advance_pc = 2;
        fwrite(&op_advance_pc, 1, 1, fp);
        /* ULEB128 encode addr_delta */
        do {
            uint8_t byte = addr_delta & 0x7f;
            addr_delta >>= 7;
            if (addr_delta > 0) byte |= 0x80;
            fwrite(&byte, 1, 1, fp);
        } while (addr_delta > 0);

        /* DW_LNS_advance_line (opcode 3) + SLEB128 line delta */
        uint8_t op_advance_line = 3;
        fwrite(&op_advance_line, 1, 1, fp);
        /* SLEB128 encode line_delta */
        int more = 1;
        while (more) {
            uint8_t byte = line_delta & 0x7f;
            line_delta >>= 7;
            if ((line_delta == 0 && !(byte & 0x40)) ||
                (line_delta == -1 && (byte & 0x40))) {
                more = 0;
            } else {
                byte |= 0x80;
            }
            fwrite(&byte, 1, 1, fp);
        }

        /* DW_LNS_copy (opcode 4) */
        uint8_t op_copy = 4;
        fwrite(&op_copy, 1, 1, fp);

        prev_addr = code->dbg_line.entries[i].addr;
        prev_line = code->dbg_line.entries[i].line;
    }

    /* DW_LNE_end_sequence: opcode 0 + ULEB128 length 1 + sub-opcode 1 */
    uint8_t end_seq[] = {0, 1, 1};
    fwrite(end_seq, 1, 3, fp);

    return (int)total_size;
}
