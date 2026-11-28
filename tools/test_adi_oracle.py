"""Compare an ADI fixture and LogHarbor's re-export with adif-io 0.6.1."""

import argparse
import json
import subprocess
import sys
import tempfile
from importlib.metadata import version
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PINNED_ORACLE = "0.6.1"


def run_cli(*arguments):
    process = subprocess.run(
        ["node", "scripts/logharbor.mjs", *(str(arg) for arg in arguments)],
        cwd=ROOT,
        check=False,
        capture_output=True,
        encoding="utf-8",
        timeout=60,
    )
    if process.returncode:
        raise RuntimeError(
            f"LogHarbor exited {process.returncode}: "
            f"{process.stderr[:300]}{process.stdout[:300]}"
        )
    result = json.loads(process.stdout)
    if not result["success"]:
        raise RuntimeError(result["message"])
    return result


def visible_fields(fields):
    # adif-io's mapping intentionally omits empty values and does not retain types.
    return {field["name"]: field["value"] for field in fields if field["value"] != ""}


def expected_rows(reader, path):
    # Read raw bytes so Python does not normalize embedded CRLF line endings.
    rows, header = reader(path.read_bytes().decode("ascii"))
    return dict(header), [dict(row) for row in rows]


def compare(reference, actual, label):
    expected_header, expected = reference
    header, rows = actual
    if header != expected_header:
        raise AssertionError(f"{label}: header fields differ")
    if len(rows) != len(expected):
        raise AssertionError(f"{label}: expected {len(expected)} records, got {len(rows)}")
    for index, (wanted, got) in enumerate(zip(expected, rows, strict=True), 1):
        if wanted != got:
            keys = sorted(key for key in wanted.keys() | got.keys() if wanted.get(key) != got.get(key))
            raise AssertionError(f"{label}: record {index} differs in {', '.join(keys)}")


def main():
    arguments = argparse.ArgumentParser(description=__doc__)
    arguments.add_argument("fixture", type=Path, help="path to an ASCII .adi or .adif fixture")
    arguments.add_argument(
        "--oracle-path",
        type=Path,
        help="directory used with pip's --target option",
    )
    options = arguments.parse_args()
    if options.oracle_path:
        sys.path.insert(0, str(options.oracle_path.resolve()))
    try:
        from adif_io import read_from_string
    except ModuleNotFoundError as exc:
        raise SystemExit(f"Install adif-io=={PINNED_ORACLE} to run this test.") from exc
    if version("adif-io") != PINNED_ORACLE:
        raise SystemExit(f"Expected adif-io=={PINNED_ORACLE} for a reproducible comparison.")

    fixture = options.fixture.resolve()
    reference = expected_rows(read_from_string, fixture)
    details = run_cli("inspect", fixture, "--detail")
    records = details["records"]
    assert details["record_count"] == len(records), "Inconsistent record count in inspect JSON"
    compare(
        reference,
        (visible_fields(details["header"]), [visible_fields(fields) for fields in records]),
        "LogHarbor decoder",
    )
    work = ROOT / "_build"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="adi-oracle-", dir=work) as directory:
        output = Path(directory) / "reexported.adi"
        run_cli("convert", fixture, output)
        compare(reference, expected_rows(read_from_string, output), "LogHarbor re-export")

    header, rows = reference
    count = sum(len(row) for row in rows)
    print(f"adif-io {PINNED_ORACLE}: {len(header)} header fields, {len(rows)} records, "
          f"{count} nonempty record fields matched on decode and re-export")


if __name__ == "__main__":
    main()
