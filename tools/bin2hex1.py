#!/usr/bin/env python3
"""Convert a flat binary firmware image into a single 8-bit Verilog $readmemh hex file."""
import sys

def main():
    if len(sys.argv) != 4:
        sys.exit(f"Usage: {sys.argv[0]} <in.bin> <out.hex> <total_bytes>")
    in_bin, out_hex, total_bytes = sys.argv[1], sys.argv[2], int(sys.argv[3])
    with open(in_bin, "rb") as f:
        data = f.read()
    if len(data) > total_bytes:
        sys.exit(f"ERROR: {in_bin} ({len(data)} B) exceeds BRAM size ({total_bytes} B)")
    padded = data + b"\x00" * (total_bytes - len(data))
    with open(out_hex, "w") as f:
        for b in padded:
            f.write(f"{b:02x}\n")
    pct = 100.0 * len(data) / total_bytes
    print(f"Generated {out_hex} ({len(data)} / {total_bytes} bytes used, {pct:.1f}%)")

if __name__ == "__main__":
    main()
