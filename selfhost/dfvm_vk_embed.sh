#!/bin/sh
# Writes the machine code of the vector kernels into the DFVM assembler.
#
# selfhost/dfvm_vk_a64.s and selfhost/dfvm_vk_x64.s hold the kernels as
# assembly, every routine in a section of its own (.vk.ID.FORM).  This
# script assembles the two files with the GNU assembler and writes the
# bytes of every routine into selfhost/dfvm_as/kernels.al as the function vk_text,
# between the two marker lines there, one string of hexadecimal digits per
# routine.  FORM is 0 for NEON, 1 for SSE2 and 2 for AVX2; the routines
# are 0 to VK_LAST, and routine 13 is the processor check of x86-64 and
# exists with form 1 only.
#
# Usage:
#   selfhost/dfvm_vk_embed.sh           rewrite vk_text in selfhost/dfvm_as/kernels.al
#   selfhost/dfvm_vk_embed.sh --check   change nothing; exit 1 when vk_text
#                                       is not what the two files assemble
#                                       to
#
# The script needs the GNU assembler and objcopy for both processors.  It
# looks for x86_64-linux-gnu-as and aarch64-linux-gnu-as (and -objcopy),
# and takes plain as and objcopy for the processor of this machine when
# they are GNU.  VK_AS_X64, VK_OBJCOPY_X64, VK_AS_A64 and VK_OBJCOPY_A64
# name other programs.  Without the tools --check prints SKIP and exits 0:
# building alang never needs them, since the assembler holds the bytes.
#
# Run it after every change to the two assembly files.  run_vec_tests.sh
# runs the check.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

AS="$ROOT/selfhost/dfvm_as/kernels.al"
VK_LAST=24
CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1

# this_machine   prints x64 or a64 for the processor of this machine
this_machine() {
    case "$(uname -m)" in
        x86_64 | amd64) echo x64 ;;
        aarch64 | arm64) echo a64 ;;
        *) echo other ;;
    esac
}

# find_tool PREFIXED PLAIN MACHINE
# Prints the cross tool PREFIXED when there is one, else PLAIN when this
# machine is a MACHINE (x64 or a64) and PLAIN is a GNU tool.
find_tool() {
    if command -v "$1" > /dev/null 2>&1; then
        echo "$1"
        return 0
    fi
    if [ "$(this_machine)" = "$3" ] && "$2" --version 2> /dev/null | grep -q GNU; then
        echo "$2"
        return 0
    fi
    return 1
}

AS_X64="${VK_AS_X64:-$(find_tool x86_64-linux-gnu-as as x64)}"
OC_X64="${VK_OBJCOPY_X64:-$(find_tool x86_64-linux-gnu-objcopy objcopy x64)}"
AS_A64="${VK_AS_A64:-$(find_tool aarch64-linux-gnu-as as a64)}"
OC_A64="${VK_OBJCOPY_A64:-$(find_tool aarch64-linux-gnu-objcopy objcopy a64)}"

if [ -z "$AS_X64" ] || [ -z "$OC_X64" ] || [ -z "$AS_A64" ] || [ -z "$OC_A64" ]; then
    if [ "$CHECK" = 1 ]; then
        echo "SKIP: dfvm_vk_embed.sh --check needs the GNU assembler and objcopy for x86-64 and aarch64"
        exit 0
    fi
    echo "dfvm_vk_embed.sh: the GNU assembler and objcopy for x86-64 and aarch64 are needed (see the top of this script)" >&2
    exit 1
fi

if ! $AS_X64 "$ROOT/selfhost/dfvm_vk_x64.s" -o "$WORK/x64.o" 2> "$WORK/x64.log"; then
    echo "dfvm_vk_embed.sh: could not assemble dfvm_vk_x64.s" >&2
    cat "$WORK/x64.log" >&2
    exit 1
fi
if ! $AS_A64 "$ROOT/selfhost/dfvm_vk_a64.s" -o "$WORK/a64.o" 2> "$WORK/a64.log"; then
    echo "dfvm_vk_embed.sh: could not assemble dfvm_vk_a64.s" >&2
    cat "$WORK/a64.log" >&2
    exit 1
fi

# routine FORM ID
# Prints the line of vk_text for one routine.
routine() {
    if [ "$1" = 0 ]; then
        $OC_A64 -O binary --only-section=".vk.$2.$1" "$WORK/a64.o" "$WORK/bin" 2> /dev/null
    else
        $OC_X64 -O binary --only-section=".vk.$2.$1" "$WORK/x64.o" "$WORK/bin" 2> /dev/null
    fi
    if [ ! -s "$WORK/bin" ]; then
        echo "dfvm_vk_embed.sh: no section .vk.$2.$1" >&2
        return 1
    fi
    printf '        if id == %s { mut r = "%s" }\n' "$2" \
        "$(od -An -tx1 -v "$WORK/bin" | tr -d ' \n' | tr 'a-f' 'A-F')"
    rm -f "$WORK/bin"
}

{
    echo 'fn vk_text(form: i64, id: i64) (r: string)'
    echo '{'
    echo '    mut r = 0'
    for form in 0 1 2; do
        echo "    if form == $form {"
        id=0
        while [ "$id" -le "$VK_LAST" ]; do
            if [ "$id" != 13 ] || [ "$form" = 1 ]; then
                routine "$form" "$id" || exit 1
            fi
            id=$((id + 1))
        done
        echo '    }'
    done
    echo '}'
} > "$WORK/text" || exit 1

# A relocation would mean that a routine refers to something outside of
# itself; its bytes would then be wrong wherever the assembler puts them.
for obj in x64 a64; do
    if grep -a -q '\.rela\.vk' "$WORK/$obj.o"; then
        echo "dfvm_vk_embed.sh: a routine in dfvm_vk_$obj.s refers to something outside of itself" >&2
        exit 1
    fi
done

if ! grep -q '^// >>> kernel code' "$AS" || ! grep -q '^// <<< kernel code' "$AS"; then
    echo "dfvm_vk_embed.sh: the marker lines are missing in $AS" >&2
    exit 1
fi

awk -v textfile="$WORK/text" '
    /^\/\/ >>> kernel code/ {
        print
        while ((getline line < textfile) > 0) print line
        skip = 1
        next
    }
    /^\/\/ <<< kernel code/ { skip = 0 }
    skip != 1 { print }
' "$AS" > "$WORK/kernels.al"

if [ "$CHECK" = 1 ]; then
    if cmp -s "$WORK/kernels.al" "$AS"; then
        echo "vk_text in selfhost/dfvm_as/kernels.al is up to date"
        exit 0
    fi
    echo "vk_text in selfhost/dfvm_as/kernels.al is not what dfvm_vk_a64.s and dfvm_vk_x64.s assemble to; run selfhost/dfvm_vk_embed.sh" >&2
    exit 1
fi

if cmp -s "$WORK/kernels.al" "$AS"; then
    echo "vk_text in selfhost/dfvm_as/kernels.al was up to date already"
else
    cp "$WORK/kernels.al" "$AS"
    echo "vk_text in selfhost/dfvm_as/kernels.al rewritten"
fi
