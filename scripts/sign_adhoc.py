#!/usr/bin/env python3
"""Rewrite Mach-O LC_CODE_SIGNATURE SuperBlob to Apple codesign-compatible CS_ADHOC format."""

import hashlib
import struct
import sys

CS_MAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CS_MAGIC_REQUIREMENTS = 0xFADE0C01
CS_MAGIC_CODEDIRECTORY = 0xFADE0C02
CS_MAGIC_BLOBWRAPPER = 0xFADE0B01

CSSLOT_CODEDIRECTORY = 0x00000000
CSSLOT_REQUIREMENTS = 0x00000002
CSSLOT_SIGNATURESLOT = 0x00010000

CS_ADHOC = 0x00000002
CS_EXECSEG_MAIN_BINARY = 0x00000001

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
MH_EXECUTE = 2
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D


def resign_macho_adhoc(binary_path: str, identifier: str) -> None:
    """Args: binary_path (str): Mach-O 文件路径; identifier (str): CodeDirectory 标识 Returns: None"""
    with open(binary_path, "rb") as f:
        raw = bytearray(f.read())

    magic = struct.unpack(">I", raw[:4])[0]
    slices = []
    if magic == FAT_MAGIC:
        nfat = struct.unpack(">I", raw[4:8])[0]
        for i in range(nfat):
            _, _, off, sz, _ = struct.unpack(">IIIII", raw[8 + i * 20 : 28 + i * 20])
            slices.append((off, sz))
    else:
        slices.append((0, len(raw)))

    ident_bytes = identifier.encode("utf-8") + b"\x00"
    req_blob = struct.pack(">III", CS_MAGIC_REQUIREMENTS, 12, 0)
    cms_blob = struct.pack(">II", CS_MAGIC_BLOBWRAPPER, 8)
    req_hash = hashlib.sha256(req_blob).digest()
    info_hash = b"\x00" * 32

    for off, sz in slices:
        data = raw[off : off + sz]
        m, _, _, filetype, ncmds = struct.unpack("<IIIII", data[:20])
        if m != MH_MAGIC_64:
            raise SystemExit(f"[ERROR] {binary_path}: unsupported Mach-O magic 0x{m:x}")

        pos = 32
        cs_off = cs_size = 0
        exec_seg_base = exec_seg_limit = 0
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack("<II", data[pos : pos + 8])
            if cmd == LC_SEGMENT_64:
                segname = data[pos + 8 : pos + 24].split(b"\x00", 1)[0]
                if segname == b"__TEXT":
                    exec_seg_base, exec_seg_limit = struct.unpack("<QQ", data[pos + 40 : pos + 56])
            elif cmd == LC_CODE_SIGNATURE:
                cs_off, cs_size = struct.unpack("<II", data[pos + 8 : pos + 16])
            pos += cmdsize

        if not cs_off or not cs_size or cs_off + cs_size > sz:
            raise SystemExit(f"[ERROR] {binary_path}: missing LC_CODE_SIGNATURE (run ldid first)")

        exec_seg_flags = CS_EXECSEG_MAIN_BINARY if filetype == MH_EXECUTE else 0
        code_limit = cs_off
        page_size = 4096
        n_code = (code_limit + page_size - 1) // page_size
        n_special = 2

        cd_hdr_size = 88
        ident_offset = cd_hdr_size
        hash_offset = ident_offset + len(ident_bytes) + n_special * 32

        hashes = bytearray()
        hashes += req_hash   # special slot -2 (Requirements)
        hashes += info_hash  # special slot -1 (Info.plist)
        for pg in range(n_code):
            start = pg * page_size
            end = min(start + page_size, code_limit)
            hashes += hashlib.sha256(data[start:end]).digest()

        cd_len = ident_offset + len(ident_bytes) + len(hashes)
        cd_hdr = struct.pack(
            ">IIIIIIIIIBBBBIIIIQQQQ",
            CS_MAGIC_CODEDIRECTORY,
            cd_len,
            0x20400,
            CS_ADHOC,
            hash_offset,
            ident_offset,
            n_special,
            n_code,
            code_limit,
            32,  # hashSize (SHA-256)
            2,   # hashType (CS_HASHTYPE_SHA256)
            0,   # platform
            12,  # pageSize (2^12 = 4096)
            0,   # spare2
            0,   # scatterOffset
            0,   # teamOffset
            0,   # spare3
            0,   # codeLimit64
            exec_seg_base,
            exec_seg_limit,
            exec_seg_flags,
        )
        cd_blob = cd_hdr + ident_bytes + hashes

        sb_hdr_size = 12 + 3 * 8
        off0 = sb_hdr_size
        off1 = off0 + len(cd_blob)
        off2 = off1 + len(req_blob)
        sb_len = off2 + len(cms_blob)

        if sb_len > cs_size:
            raise SystemExit(
                f"[ERROR] {binary_path}: SuperBlob ({sb_len}) exceeds allocated LC_CODE_SIGNATURE ({cs_size})"
            )

        sb = (
            struct.pack(
                ">IIIIIIIII",
                CS_MAGIC_EMBEDDED_SIGNATURE,
                sb_len,
                3,
                CSSLOT_CODEDIRECTORY,
                off0,
                CSSLOT_REQUIREMENTS,
                off1,
                CSSLOT_SIGNATURESLOT,
                off2,
            )
            + cd_blob
            + req_blob
            + cms_blob
        )
        raw[off + cs_off : off + cs_off + cs_size] = sb + b"\x00" * (cs_size - len(sb))

    with open(binary_path, "wb") as f:
        f.write(raw)


def main() -> None:
    """Args: None Returns: None"""
    if len(sys.argv) != 3:
        raise SystemExit(f"Usage: {sys.argv[0]} <macho-binary> <identifier>")
    resign_macho_adhoc(sys.argv[1], sys.argv[2])


if __name__ == "__main__":
    main()
