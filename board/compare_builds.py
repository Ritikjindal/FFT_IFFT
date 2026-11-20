"""Compare two Vivado utilization reports and their N=16 UART captures."""

import argparse
from decimal import Decimal, InvalidOperation
from pathlib import Path
import sys

from receive_capture import receive


RESOURCES = ("Slice LUTs", "Slice Registers", "DSPs", "Block RAM Tile")


def read_utilization(path):
    counts = {}
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        fields = line.split("|", 3)
        if len(fields) != 4 or fields[0].strip():
            continue
        resource, used = fields[1].strip(), fields[2].strip()
        if resource not in RESOURCES:
            continue
        try:
            count = Decimal(used.replace(",", ""))
        except InvalidOperation as error:
            raise ValueError(f"{path}: invalid {resource} count {used!r}") from error
        if resource in counts and counts[resource] != count:
            raise ValueError(f"{path}: conflicting {resource} counts")
        counts[resource] = count
    missing = [resource for resource in RESOURCES if resource not in counts]
    if missing:
        raise ValueError(f"{path}: missing utilization rows: {', '.join(missing)}")
    return counts


def check_capture(path, expected_design):
    with path.open("rb") as stream:
        frame, errors = receive(stream)
    actual_design = frame.splitlines()[0].split()[1]
    if actual_design != expected_design:
        raise ValueError(f"{path}: expected a {expected_design} capture, found {actual_design}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--naive-util", type=Path, required=True)
    parser.add_argument("--asap-util", type=Path, required=True)
    parser.add_argument("--naive-capture", type=Path, required=True)
    parser.add_argument("--asap-capture", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    naive = read_utilization(args.naive_util)
    asap = read_utilization(args.asap_util)
    lines = [
        "ZedBoard N=16 | Naive vs. ASAP",
        "",
        "Vivado resource use (whole board design, including capture and readout)",
        f"{'Resource':<20}{'Naive':>10}{'ASAP':>10}{'Saved by ASAP':>16}",
    ]
    for name in RESOURCES:
        lines.append(
            f"{name:<20}{naive[name]:>10f}{asap[name]:>10f}{naive[name] - asap[name]:>16f}"
        )

    lines.extend(["", "UART results (first frame checked against the fixed-point model)"])
    failed = False
    for design, path in (("NAIVE", args.naive_capture), ("ASAP", args.asap_capture)):
        errors = check_capture(path, design)
        failed |= bool(errors)
        if errors:
            lines.append(f"{design}: FAIL")
            lines.extend(f"  {error}" for error in errors)
        else:
            lines.append(f"{design}: PASS (8 FFT pairs and 8 final IFFT pairs match)")

    lines.extend([
        "",
        "Source files",
        f"Naive utilization: {args.naive_util.resolve()}",
        f"ASAP utilization:  {args.asap_util.resolve()}",
        f"Naive UART capture: {args.naive_capture.resolve()}",
        f"ASAP UART capture:  {args.asap_capture.resolve()}",
    ])
    with args.output.open("x", encoding="utf-8") as report:
        report.write("\n".join(lines) + "\n")
    print(f"Saved {args.output}")
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        sys.exit(str(error))
