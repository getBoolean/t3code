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
from dataclasses import dataclass
from pathlib import Path

TARGET_SYMBOLS = frozenset({
    b"___cxa_increment_exception_refcount",
    b"___cxa_decrement_exception_refcount",
})

LIBCXX = b"/usr/lib/libc++.1.dylib"
LIBCXXABI = b"/usr/lib/libc++abi.dylib"

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF

LC_SYMTAB = 0x02
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x80000022
LC_DYLD_CHAINED_FIXUPS = 0x80000034
DYLIB_COMMANDS = frozenset({0x0C, 0x20, 0x80000018, 0x8000001F, 0x80000023})


def read_uleb128(buf: memoryview, pos: int, limit: int) -> tuple[int, int]:
    result = 0
    shift = 0
    while pos < limit:
        byte = buf[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if (byte & 0x80) == 0:
            return result, pos
        shift += 7
    raise RuntimeError(f"Truncated ULEB128 at offset {pos}")


def skip_sleb128(buf: memoryview, pos: int, limit: int) -> int:
    while pos < limit:
        byte = buf[pos]
        pos += 1
        if (byte & 0x80) == 0:
            return pos
    raise RuntimeError(f"Truncated SLEB128 at offset {pos}")


def read_cstr(buf: memoryview, pos: int, limit: int) -> tuple[bytes, int]:
    end = pos
    while end < limit and buf[end] != 0:
        end += 1
    if end >= limit:
        raise RuntimeError(f"Unterminated C string at offset {pos}")
    return bytes(buf[pos:end]), end + 1


@dataclass
class MachOSlice:
    data: bytearray
    offset: int
    libcxx_ord: int
    libcxxabi_ord: int
    dyld_info: tuple[int, int, int, int] | None
    chained_fixups_off: int | None
    symtab: tuple[int, int, int] | None

    @classmethod
    def parse(cls, data: bytearray, offset: int) -> MachOSlice:
        magic, _cpu, _sub, _ft, ncmds, _sz, _fl, _res = struct.unpack_from("<8I", data, offset)
        if magic != MH_MAGIC_64:
            raise RuntimeError(f"Unsupported Mach-O magic 0x{magic:08x} at offset {offset}")

        dylibs: list[bytes] = []
        dyld_info = None
        chained_fixups_off = None
        symtab = None

        pos = offset + 32
        view = memoryview(data)
        limit = len(data)
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack_from("<2I", data, pos)
            if cmd in DYLIB_COMMANDS:
                (name_off,) = struct.unpack_from("<I", data, pos + 8)
                name, _ = read_cstr(view, pos + name_off, pos + cmdsize)
                dylibs.append(name)
            elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
                fields = struct.unpack_from("<10I", data, pos + 8)
                dyld_info = (fields[2], fields[3], fields[6], fields[7])
            elif cmd == LC_DYLD_CHAINED_FIXUPS:
                (chained_fixups_off, _) = struct.unpack_from("<2I", data, pos + 8)
            elif cmd == LC_SYMTAB:
                symoff, nsyms, stroff, _ = struct.unpack_from("<4I", data, pos + 8)
                symtab = (symoff, nsyms, stroff)
            pos += cmdsize
            if pos > limit:
                raise RuntimeError("Mach-O load commands extend past end of file")

        if LIBCXX not in dylibs or LIBCXXABI not in dylibs:
            raise RuntimeError(f"Expected both libc++ and libc++abi in LC_LOAD_DYLIB; got {dylibs}")

        return cls(
            data=data,
            offset=offset,
            libcxx_ord=dylibs.index(LIBCXX) + 1,
            libcxxabi_ord=dylibs.index(LIBCXXABI) + 1,
            dyld_info=dyld_info,
            chained_fixups_off=chained_fixups_off,
            symtab=symtab,
        )

    def rebind(self) -> tuple[int, int, int]:
        patched = already = 0
        if self.dyld_info is not None:
            bind_off, bind_size, lazy_off, lazy_size = self.dyld_info
            for stream_off, stream_size in ((bind_off, bind_size), (lazy_off, lazy_size)):
                p, a = self.rebind_bind_stream(stream_off, stream_size)
                patched += p
                already += a
        elif self.chained_fixups_off is not None:
            patched, already = self.rebind_chained_fixups(self.chained_fixups_off)
        else:
            raise RuntimeError("Mach-O slice has neither LC_DYLD_INFO_ONLY nor LC_DYLD_CHAINED_FIXUPS")

        sym_patched = self.rebind_symtab(*self.symtab) if self.symtab is not None else 0
        return patched, already, sym_patched

    def rebind_bind_stream(self, stream_off: int, stream_size: int) -> tuple[int, int]:
        if stream_off == 0 or stream_size == 0:
            return 0, 0
        pos = self.offset + stream_off
        end = pos + stream_size
        view = memoryview(self.data)

        cur_ord: int | None = None
        cur_ord_pos: int | None = None
        cur_sym: bytes | None = None
        ord_users: dict[int, set[bytes]] = {}
        to_patch: set[int] = set()
        already = 0

        while pos < end:
            op_pos = pos
            byte = view[pos]
            pos += 1
            opcode, imm = byte & 0xF0, byte & 0x0F

            if opcode == 0x00:  # DONE
                cur_ord = cur_ord_pos = cur_sym = None
            elif opcode == 0x10:  # SET_DYLIB_ORDINAL_IMM
                cur_ord, cur_ord_pos = imm, op_pos
            elif opcode == 0x20:  # SET_DYLIB_ORDINAL_ULEB
                cur_ord, pos = read_uleb128(view, pos, end)
                cur_ord_pos = None
            elif opcode == 0x30:  # SET_DYLIB_SPECIAL_IMM
                cur_ord = -((~imm & 0x0F) + 1) if imm else 0
                cur_ord_pos = None
            elif opcode == 0x40:  # SET_SYMBOL_TRAILING_FLAGS_IMM
                cur_sym, pos = read_cstr(view, pos, end)
            elif opcode == 0x50:  # SET_TYPE_IMM
                pass
            elif opcode == 0x60:  # SET_ADDEND_SLEB
                pos = skip_sleb128(view, pos, end)
            elif opcode in (0x70, 0x80):  # SET_SEGMENT_AND_OFFSET_ULEB / ADD_ADDR_ULEB
                _, pos = read_uleb128(view, pos, end)
            elif opcode in (0x90, 0xA0, 0xB0, 0xC0):  # DO_BIND variants
                if opcode == 0xA0:
                    _, pos = read_uleb128(view, pos, end)
                elif opcode == 0xC0:
                    _, pos = read_uleb128(view, pos, end)
                    _, pos = read_uleb128(view, pos, end)
                if cur_sym is not None:
                    if cur_ord_pos is not None:
                        ord_users.setdefault(cur_ord_pos, set()).add(cur_sym)
                    if cur_sym in TARGET_SYMBOLS:
                        if cur_ord == self.libcxx_ord:
                            if cur_ord_pos is None:
                                raise RuntimeError(f"{cur_sym.decode()} does not use SET_DYLIB_ORDINAL_IMM")
                            to_patch.add(cur_ord_pos)
                        elif cur_ord == self.libcxxabi_ord:
                            already += 1
            elif opcode == 0xD0:  # THREADED
                if imm == 0x00:
                    _, pos = read_uleb128(view, pos, end)
            else:
                raise RuntimeError(f"Unknown dyld bind opcode 0x{byte:02x} at offset {op_pos}")

        if to_patch and self.libcxxabi_ord > 15:
            raise RuntimeError(f"libc++abi ordinal {self.libcxxabi_ord} exceeds 4-bit immediate limit")
        for ord_pos in sorted(to_patch):
            if not ord_users[ord_pos].issubset(TARGET_SYMBOLS):
                raise RuntimeError(f"SET_DYLIB_ORDINAL_IMM at {ord_pos} is shared with {ord_users[ord_pos]}")
            self.data[ord_pos] = 0x10 | self.libcxxabi_ord
        return len(to_patch), already

    def rebind_chained_fixups(self, fixups_off: int) -> tuple[int, int]:
        base = self.offset + fixups_off
        _ver, _starts, imports_off, syms_off, count, fmt, syms_fmt = struct.unpack_from("<7I", self.data, base)
        if syms_fmt != 0:
            raise RuntimeError(f"Unsupported compressed chained symbols format: {syms_fmt}")
        # Formats: 1 = IMPORT (4B), 2 = IMPORT_ADDEND (8B), 3 = IMPORT_ADDEND64 (16B).
        strides = {1: 4, 2: 8, 3: 16}
        if fmt not in strides:
            raise RuntimeError(f"Unsupported chained imports format: {fmt}")

        stride = strides[fmt]
        view = memoryview(self.data)
        limit = len(self.data)
        patched = already = 0
        for i in range(count):
            entry_off = base + imports_off + i * stride
            if fmt == 3:
                (raw,) = struct.unpack_from("<Q", self.data, entry_off)
                lib_ord, name_off, ord_mask = raw & 0xFFFF, (raw >> 32) & 0xFFFFFFFF, 0xFFFF
                pack_fmt = "<Q"
            else:
                (raw,) = struct.unpack_from("<I", self.data, entry_off)
                lib_ord, name_off, ord_mask = raw & 0xFF, (raw >> 9) & 0x7FFFFF, 0xFF
                pack_fmt = "<I"
            sym, _ = read_cstr(view, base + syms_off + name_off, limit)
            if sym in TARGET_SYMBOLS:
                if lib_ord == self.libcxx_ord:
                    struct.pack_into(pack_fmt, self.data, entry_off, (raw & ~ord_mask) | (self.libcxxabi_ord & ord_mask))
                    patched += 1
                elif lib_ord == self.libcxxabi_ord:
                    already += 1
        return patched, already

    def rebind_symtab(self, symoff: int, nsyms: int, stroff: int) -> int:
        view = memoryview(self.data)
        limit = len(self.data)
        patched = 0
        for i in range(nsyms):
            off = self.offset + symoff + i * 16
            n_strx, n_type, _sect, n_desc, _val = struct.unpack_from("<IBBHQ", self.data, off)
            if (n_type & 0x0E) != 0 or ((n_desc >> 8) & 0xFF) != self.libcxx_ord:
                continue
            sym, _ = read_cstr(view, self.offset + stroff + n_strx, limit)
            if sym in TARGET_SYMBOLS:
                new_desc = (n_desc & 0x00FF) | ((self.libcxxabi_ord & 0xFF) << 8)
                struct.pack_into("<H", self.data, off + 6, new_desc)
                patched += 1
        return patched


def slice_offsets(data: bytearray) -> list[int]:
    (magic_be,) = struct.unpack_from(">I", data, 0)
    if magic_be != FAT_MAGIC:
        return [0]
    (nfat,) = struct.unpack_from(">I", data, 4)
    return [struct.unpack_from(">5I", data, 8 + i * 20)[2] for i in range(nfat)]


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: rebind-ios17-rndeps.py <path/to/ReactNativeDependencies>", file=sys.stderr)
        return 2

    binary = Path(sys.argv[1])
    if not binary.is_file():
        print(f"error: binary not found: {binary}", file=sys.stderr)
        return 1

    data = bytearray(binary.read_bytes())
    total_patched = total_already = total_sym = 0
    for off in slice_offsets(data):
        p, a, s = MachOSlice.parse(data, off).rebind()
        total_patched += p
        total_already += a
        total_sym += s

    if total_patched > 0 or total_sym > 0:
        binary.write_bytes(data)
        print(f"rebound {total_patched} dyld bind(s) and {total_sym} symtab entry(ies) from libc++ to libc++abi in {binary}")
    elif total_already > 0:
        print(f"{binary}: already rebound ({total_already} symbol(s) on libc++abi)")
    else:
        print(f"{binary}: no target libc++ imports found (nothing to rebind)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
