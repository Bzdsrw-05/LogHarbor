"""Report handwritten MoonBit runtime code rather than tests or data tables."""

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = ("adi", "adx", "catalog", "curate", "exchange", "host", "ledger", "model", "reconcile", "stream")
STRUCTURE = re.compile(r"[(){}\[\],]+$")


def package_count(package):
    source = [
        path
        for path in (ROOT / package).glob("*.mbt")
        if not path.name.endswith(("_test.mbt", "_wbtest.mbt"))
        and path.name != "official_tables.mbt"
    ]
    runtime = [
        line.strip()
        for path in source
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.strip().startswith("//")
    ]
    strict = [line for line in runtime if not STRUCTURE.fullmatch(line)]
    return len(runtime), len(strict)


def main():
    total = stricter_total = 0
    for package in PACKAGES:
        normal, strict = package_count(package)
        print(f"{package:12} {normal:5} {strict:5}")
        total += normal
        stricter_total += strict
    print(f"{'total':12} {total:5} {stricter_total:5}")
    print("Columns: nonblank/noncomment runtime lines; additionally excludes punctuation-only lines.")
    if stricter_total < 4000:
        raise SystemExit("Effective code threshold was not satisfied.")


if __name__ == "__main__":
    main()
