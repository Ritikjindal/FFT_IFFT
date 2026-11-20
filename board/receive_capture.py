"""Save one ZedBoard UART frame and compare it with the first model frame."""
import argparse
from pathlib import Path
import re
import sys

VECTORS = Path(__file__).resolve().parents[1] / "vectors"
SIZES = (16, 32, 64, 128, 256, 512, 1024)


def receive(stream, vectors=VECTORS, *, size=16, interleaved=False):
    while True:
        line = stream.readline()
        if line.startswith(b"BEGIN "):
            break
        if not line:
            raise ValueError("Timed out or reached EOF waiting for BEGIN. Arm the receiver before pressing Start.")
    header = line.decode("ascii").strip()
    match = re.fullmatch(r"BEGIN (ASAP|NAIVE) (PASS|FAIL)", header)
    if not match:
        raise ValueError(f"Invalid frame header: {header!r}")
    design, status = match.groups()
    lines = [header]
    errors = []
    prefix = "il_" if interleaved else ""
    pair_count = size if interleaved else size // 2
    for section, width, reference in (
        ("FFT", 5, "fft_out"), ("IFFT", 4, design.lower() + "_out")
    ):
        heading = stream.readline().decode("ascii").strip()
        if heading != section:
            raise ValueError(f"Expected {section}, received {heading!r}")
        lines.append(section)
        reference_path = vectors / f"{prefix}{reference}_N{size}.hex"
        expected = reference_path.read_text().splitlines()[:pair_count]
        if len(expected) != pair_count:
            raise ValueError(f"{reference_path}: expected at least {pair_count} rows")
        field_pattern = re.compile(f"[0-9a-f]{{{width}}}")
        for row in range(pair_count):
            fields = stream.readline().decode("ascii").strip().lower().split()
            if len(fields) != 4 or any(not field_pattern.fullmatch(f) for f in fields):
                raise ValueError(f"Invalid {section} row {row}: {fields}")
            lines.append(" ".join(fields))
            if fields != expected[row].lower().split():
                errors.append(f"{section} row {row}: got {lines[-1]}, expected {expected[row]}")
    if stream.readline().strip() != b"END":
        raise ValueError("Missing frame terminator")
    if status != "PASS":
        errors.append("FPGA self-test reported FAIL (includes valid timing).")
    return "\n".join(lines + ["END", ""]), errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--port", help="ZedBoard UART COM port")
    source.add_argument("--input", type=Path, help="check a previously captured or simulated text file")
    parser.add_argument("--output", type=Path, default=Path("capture.txt"))
    parser.add_argument("--size", type=int, choices=SIZES, default=16,
                        help="FFT size used in the board build (default: 16)")
    parser.add_argument("--interleaved", action="store_true",
                        help="check a two-channel capture against the interleaved vectors")
    parser.add_argument("--vectors-dir", type=Path, default=VECTORS,
                        help="directory containing the expected FFT and IFFT vectors")
    args = parser.parse_args()
    if args.input:
        stream = args.input.open("rb")
    else:
        import serial
        stream = serial.Serial(args.port, 115200, timeout=60)
        print("Receiver ready. Press the board start button.", flush=True)
    with stream:
        frame, errors = receive(stream, args.vectors_dir, size=args.size, interleaved=args.interleaved)
    # Preserve previous measurements; choose a fresh output name for each run.
    with args.output.open("x", encoding="ascii") as output:
        output.write(frame)
    print(f"Saved {args.output}")
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    if args.interleaved:
        print(f"PASS: all {args.size} FFT rows and {args.size} final X/Y rows match the fixed-point model.")
    else:
        pairs = "eight" if args.size == 16 else str(args.size // 2)
        print(f"PASS: all {pairs} FFT pairs and {pairs} IFFT pairs match the fixed-point model.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
