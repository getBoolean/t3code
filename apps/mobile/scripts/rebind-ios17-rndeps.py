#!/usr/bin/env python3
"""Rebind folly's two iOS 18-only libc++ exception-refcount imports to libc++abi.

Prebuilt ReactNativeDependencies.framework (linked against the iOS 18.5 SDK) binds
___cxa_increment_exception_refcount and ___cxa_decrement_exception_refcount to
/usr/lib/libc++.1.dylib. iOS 17.0 exports them only from /usr/lib/libc++abi.dylib,
which the framework already links. Patching those ordinals in place lets iOS 17.0
use prebuilt React Native without rebuilding from source.
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

TARGET_SYMBOLS = frozenset({
    b"___cxa_increment_exception_refcount",
    b"___cxa_decrement_exception_refcount",
})

LIBCXX = b"/usr/lib/libc++.1.dylib"
LIBCXXABI = b"/usr/lib/libc++abi.dylib"

FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
MH_MAGIC_64 = 0xFEEDFACF

LC_SYMTAB = 0x02
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_UPWARD_DYLIB = 0x80000023
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x80000022
LC_DYLD_CHAINED_FIXUPS = 0x80000034

DYLIB_COMMANDS = frozenset({
    LC_LOAD_DYLIB,
    LC_LOAD_WEAK_DYLIB,
    LC_REEXPORT_DYLIB,
    LC_LAZY_LOAD_DYLIB,
    LC_LOAD_UPWARD_DYLIB,
})


def read_uleb128(buf: memoryview, pos: int) -> tuple[int, int]:
    result = 0
    shift = 0
    while True:
        byte = buf[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if (byte & 0x80) == 0:
            return result, pos
        shift += 7


def read_sleb128(buf: memoryview, pos: int) -> tuple[int, int]:
    result = 0
    shift = 0
    while True:
        byte = buf[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        shift += 7
        if (byte & 0x80) == 0:
            if byte & 0x40:
                result |= -(1 << shift)
            return result, pos


def read_cstr(buf: memoryview, pos: int) -> tuple[bytes, int]:
    end = pos
    while buf[end] != 0:
        end += 1
    return bytes(buf[pos:end]), end + 1


def patch_bind_stream(
    data: bytearray,
    slice_off: int,
    stream_off: int,
    stream_size: int,
    libcxx_ord: int,
    libcxxabi_ord: int,
) -> tuple[int, int]:
    """Patch BIND_OPCODE_SET_DYLIB_ORDINAL_IMM bytes for TARGET_SYMBOLS.

    Returns (patched_count, already_rebound_count).
    """
    if stream_off == 0 or stream_size == 0:
        return 0, 0
    view = memoryview(data)[slice_off : slice_off + stream_off + stream_size]
    pos = stream_off
    end = stream_off + stream_size

    cur_ord: int | None = None
    cur_ord_pos: int | None = None
    cur_sym: bytes | None = None

    # Map SET_DYLIB_ORDINAL_IMM byte offset -> set of symbols bound while it was active.
    ord_users: dict[int, set[bytes]] = {}
    to_patch: set[int] = set()
    already_rebound = 0

    while pos < end:
        op_pos = pos
        byte = view[pos]
        pos += 1
        opcode = byte & 0xF0
        imm = byte & 0x0F

        if opcode == 0x00:  # BIND_OPCODE_DONE
            cur_ord = None
            cur_ord_pos = None
            cur_sym = None
        elif opcode == 0x10:  # BIND_OPCODE_SET_DYLIB_ORDINAL_IMM
            cur_ord = imm
            cur_ord_pos = op_pos
        elif opcode == 0x20:  # BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB
            cur_ord, pos = read_uleb128(view, pos)
            cur_ord_pos = None
        elif opcode == 0x30:  # BIND_OPCODE_SET_DYLIB_SPECIAL_IMM
            cur_ord = -((~imm & 0x0F) + 1) if imm else 0
            cur_ord_pos = None
        elif opcode == 0x40:  # BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM
            cur_sym, pos = read_cstr(view, pos)
        elif opcode == 0x50:  # BIND_OPCODE_SET_TYPE_IMM
            pass
        elif opcode == 0x60:  # BIND_OPCODE_SET_ADDEND_SLEB
            _, pos = read_sleb128(view, pos)
        elif opcode == 0x70:  # BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB
            _, pos = read_uleb128(view, pos)
        elif opcode == 0x80:  # BIND_OPCODE_ADD_ADDR_ULEB
            _, pos = read_uleb128(view, pos)
        elif opcode in (0x90, 0xA0, 0xB0, 0xC0):  # DO_BIND variants
            if opcode == 0xA0:
                _, pos = read_uleb128(view, pos)
            elif opcode == 0xC0:
                _, pos = read_uleb128(view, pos)
                _, pos = read_uleb128(view, pos)

            if cur_sym is not None:
                if cur_ord_pos is not None:
                    ord_users.setdefault(cur_ord_pos, set()).add(cur_sym)
                if cur_sym in TARGET_SYMBOLS:
                    if cur_ord == libcxx_ord:
                        if cur_ord_pos is None:
                            raise RuntimeError(
                                f"{cur_sym.decode()} does not use SET_DYLIB_ORDINAL_IMM; cannot patch in place"
                            )
                        to_patch.add(cur_ord_pos)
                    elif cur_ord == libcxxabi_ord:
                        already_rebound += 1
        elif opcode == 0xD0:  # BIND_OPCODE_THREADED
            if imm == 0x00:
                _, pos = read_uleb128(view, pos)
        else:
            raise RuntimeError(f"Unknown dyld bind opcode 0x{byte:02x} at offset {op_pos}")

    for ord_pos in sorted(to_patch):
        users = ord_users[ord_pos]
        if not users.issubset(TARGET_SYMBOLS):
            raise RuntimeError(
                f"SET_DYLIB_ORDINAL_IMM at {ord_pos} is shared with non-target symbols: {users}"
            )
        if libcxxabi_ord > 15:
            raise RuntimeError(f"libc++abi ordinal {libcxxabi_ord} exceeds 4-bit immediate limit")
        data[slice_off + ord_pos] = 0x10 | libcxxabi_ord

    return len(to_patch), already_rebound


def patch_chained_fixups(
    data: bytearray,
    slice_off: int,
    fixups_off: int,
    libcxx_ord: int,
    libcxxabi_ord: int,
) -> tuple[int, int]:
    """Patch DYLD_CHAINED_IMPORT entries for TARGET_SYMBOLS (minos >= 15.0 format)."""
    base = slice_off + fixups_off
    (
        _fixups_version,
        _starts_offset,
        imports_offset,
        symbols_offset,
        imports_count,
        imports_format,
        symbols_format,
    ) = struct.unpack_from("<7I", data, base)
    if symbols_format != 0:
        raise RuntimeError(f"Unsupported compressed chained symbols format: {symbols_format}")
    if imports_format != 1:
        raise RuntimeError(f"Unsupported chained imports format: {imports_format}")

    view = memoryview(data)
    patched = 0
    already = 0
    for i in range(imports_count):
        entry_off = base + imports_offset + i * 4
        (raw,) = struct.unpack_from("<I", data, entry_off)
        lib_ord = raw & 0xFF
        name_off = (raw >> 9) & 0x7FFFFF
        sym, _ = read_cstr(view, base + symbols_offset + name_off)
        if sym in TARGET_SYMBOLS:
            if lib_ord == libcxx_ord:
                struct.pack_into("<I", data, entry_off, (raw & ~0xFF) | (libcxxabi_ord & 0xFF))
                patched += 1
            elif lib_ord == libcxxabi_ord:
                already += 1
    return patched, already


def patch_symtab(
    data: bytearray,
    slice_off: int,
    symoff: int,
    nsyms: int,
    stroff: int,
    libcxx_ord: int,
    libcxxabi_ord: int,
) -> int:
    view = memoryview(data)
    patched = 0
    for i in range(nsyms):
        off = slice_off + symoff + i * 16
        n_strx, n_type, _n_sect, n_desc, _n_value = struct.unpack_from("<IBBHQ", data, off)
        # Undefined external symbol (N_UNDF == 0)
        if (n_type & 0x0E) != 0:
            continue
        ord_val = (n_desc >> 8) & 0xFF
        if ord_val != libcxx_ord:
            continue
        sym, _ = read_cstr(view, slice_off + stroff + n_strx)
        if sym in TARGET_SYMBOLS:
            new_desc = (n_desc & 0x00FF) | ((libcxxabi_ord & 0xFF) << 8)
            struct.pack_into("<H", data, off + 6, new_desc)
            patched += 1
    return patched


def patch_slice(data: bytearray, slice_off: int) -> tuple[int, int, int]:
    (magic, _cputype, _cpusubtype, _filetype, ncmds, _sizeofcmds, _flags, _reserved) = (
        struct.unpack_from("<8I", data, slice_off)
    )
    if magic != MH_MAGIC_64:
        raise RuntimeError(f"Unsupported Mach-O magic 0x{magic:08x} at offset {slice_off}")

    dylibs: list[bytes] = []
    dyld_info: tuple[int, int, int, int] | None = None
    chained_fixups_off: int | None = None
    symtab: tuple[int, int, int] | None = None

    pos = slice_off + 32
    view = memoryview(data)
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, pos)
        if cmd in DYLIB_COMMANDS:
            (name_off,) = struct.unpack_from("<I", data, pos + 8)
            name, _ = read_cstr(view, pos + name_off)
            dylibs.append(name)
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
            (
                _rebase_off,
                _rebase_size,
                bind_off,
                bind_size,
                _weak_off,
                _weak_size,
                lazy_off,
                lazy_size,
                _export_off,
                _export_size,
            ) = struct.unpack_from("<10I", data, pos + 8)
            dyld_info = (bind_off, bind_size, lazy_off, lazy_size)
        elif cmd == LC_DYLD_CHAINED_FIXUPS:
            (dataoff, _datasize) = struct.unpack_from("<2I", data, pos + 8)
            chained_fixups_off = dataoff
        elif cmd == LC_SYMTAB:
            (symoff, nsyms, stroff, _strsize) = struct.unpack_from("<4I", data, pos + 8)
            symtab = (symoff, nsyms, stroff)
        pos += cmdsize

    if LIBCXX not in dylibs or LIBCXXABI not in dylibs:
        raise RuntimeError(f"Expected both libc++ and libc++abi in LC_LOAD_DYLIB; got {dylibs}")

    libcxx_ord = dylibs.index(LIBCXX) + 1
    libcxxabi_ord = dylibs.index(LIBCXXABI) + 1

    patched = 0
    already = 0
    if dyld_info is not None:
        bind_off, bind_size, lazy_off, lazy_size = dyld_info
        p1, a1 = patch_bind_stream(data, slice_off, bind_off, bind_size, libcxx_ord, libcxxabi_ord)
        p2, a2 = patch_bind_stream(data, slice_off, lazy_off, lazy_size, libcxx_ord, libcxxabi_ord)
        patched += p1 + p2
        already += a1 + a2
    elif chained_fixups_off is not None:
        p, a = patch_chained_fixups(data, slice_off, chained_fixups_off, libcxx_ord, libcxxabi_ord)
        patched += p
        already += a
    else:
        raise RuntimeError("Mach-O slice has neither LC_DYLD_INFO_ONLY nor LC_DYLD_CHAINED_FIXUPS")

    sym_patched = 0
    if symtab is not None:
        symoff, nsyms, stroff = symtab
        sym_patched = patch_symtab(data, slice_off, symoff, nsyms, stroff, libcxx_ord, libcxxabi_ord)

    return patched, already, sym_patched


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: rebind-ios17-rndeps.py <path/to/ReactNativeDependencies>", file=sys.stderr)
        return 2

    binary = Path(sys.argv[1])
    if not binary.is_file():
        print(f"error: binary not found: {binary}", file=sys.stderr)
        return 1

    data = bytearray(binary.read_bytes())
    (magic_be,) = struct.unpack_from(">I", data, 0)

    slice_offsets: list[int] = []
    if magic_be == FAT_MAGIC:
        (nfat,) = struct.unpack_from(">I", data, 4)
        for i in range(nfat):
            _cputype, _cpusubtype, offset, _size, _align = struct.unpack_from(">5I", data, 8 + i * 20)
            slice_offsets.append(offset)
    else:
        slice_offsets.append(0)

    total_patched = 0
    total_already = 0
    total_sym = 0
    for off in slice_offsets:
        p, a, s = patch_slice(data, off)
        total_patched += p
        total_already += a
        total_sym += s

    if total_patched > 0 or total_sym > 0:
        binary.write_bytes(data)
        print(
            f"rebound {total_patched} dyld bind(s) and {total_sym} symtab entry(ies) "
            f"from libc++ to libc++abi in {binary}"
        )
    elif total_already > 0:
        print(f"{binary}: already rebound ({total_already} symbol(s) on libc++abi)")
    else:
        print(f"{binary}: no target libc++ imports found (nothing to rebind)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
