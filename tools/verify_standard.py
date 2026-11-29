"""Compare LogHarbor with publisher data and an independent XML implementation."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from urllib.request import Request, urlopen
from zipfile import ZipFile

from lxml import etree

ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "https://adif.org.uk/318/"
ARCHIVE = "ADIF_318_resources_2026_10_12.zip"
CHECKSUMS = {
    ARCHIVE: "d211e1d41adaf7fc341c73a8a3a56c343534aac57043b7474f7df2d528e56d8c",
    "adx318.xsd": "d0ed5df329d6a149691e52157c59b1a2b1ee927f8fad13dda84f3d2da4174ae7",
    "adx318generic.xsd": "85728da95e3b47ba0fcfad14e246b050b5772156be36e40768b6dd23c31c7123",
}
OFFICIAL_QSOS = 6202


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked_file(path, name):
    if not path.is_file() or digest(path) != CHECKSUMS[name]:
        raise ValueError(f"{name}: SHA-256 does not match the pinned ADIF resource")
    return path


def resource(directory, name):
    path = directory / name
    if not path.exists():
        request = Request(UPSTREAM + name, headers={"User-Agent": "LogHarbor Verification"})
        with urlopen(request, timeout=30) as response:
            data = response.read(4 * 1024 * 1024)
        if hashlib.sha256(data).hexdigest() != CHECKSUMS[name]:
            raise ValueError(f"{name}: download SHA-256 mismatch")
        path.write_bytes(data)
    return checked_file(path, name)


def run_cli(*args, code=0):
    run = subprocess.run(
        ["node", "scripts/logharbor.mjs", *(str(a) for a in args)],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=45,
    )
    if run.returncode != code:
        raise AssertionError(f"{args}: exit {run.returncode} != {code}: {run.stderr} {run.stdout[:750]}")
    result = json.loads(run.stdout)
    assert result["success"] == (code != 2), result
    return result


def xml(path):
    parser = etree.XMLParser(resolve_entities=False, load_dtd=False, no_network=True)
    return etree.parse(str(path), parser)


def xml_fields(parent, header):
    for element in parent:
        if not isinstance(element.tag, str):
            continue
        tag = element.tag
        kind = element.get("TYPE", "").upper()
        value = "".join(element.itertext())
        if tag == "APP":
            tag = "APP_" + element.get("PROGRAMID").upper() + "_" + element.get("FIELDNAME").upper()
        if tag == "USERDEF":
            if header:
                tag = "USERDEF" + str(int(element.get("FIELDID")))
                constraint = element.get("ENUM") or element.get("RANGE")
                value = value.upper() + ("," + constraint if constraint else "")
            else:
                tag = element.get("FIELDNAME").upper()
                kind = ""
        yield tag, kind, value


def fields(result):
    return [(field["name"], field["type"], field["value"]) for field in result]


def expected_xml(tree):
    header = list(xml_fields(tree.find("HEADER"), True))
    records = [list(xml_fields(record, False)) for record in tree.findall("RECORDS/RECORD")]
    return header, records


def check_adx(path, canonical, schemas):
    independent = xml(path)
    for schema in schemas:
        schema.assertValid(independent)
    reference_header, reference_records = expected_xml(independent)
    assert len(reference_records) == OFFICIAL_QSOS
    decoded = run_cli("inspect", path, "--detail")
    assert decoded["record_count"] == OFFICIAL_QSOS
    assert fields(decoded["header"]) == reference_header
    for row, (actual, expected) in enumerate(zip(decoded["records"], reference_records, strict=True)):
        assert fields(actual) == expected, f"ADX field mismatch on record {row}"
    validation = run_cli("validate", path)
    assert validation["issue_count"] == 0, validation["issues"][:5]
    run_cli("convert", path, canonical)
    reencoded = xml(canonical)
    for schema in schemas:
        schema.assertValid(reencoded)
    assert expected_xml(reencoded) == (reference_header, reference_records)
    expected_app = [tuple(sorted(e.attrib.items())) for e in independent.findall(".//APP")]
    actual_app = [tuple(sorted(e.attrib.items())) for e in reencoded.findall(".//APP")]
    assert expected_app == actual_app
    return sum(len(row) for row in reference_records)


def check_adi(path, canonical, schemas):
    reference = run_cli("inspect", path, "--detail")
    assert reference["record_count"] == OFFICIAL_QSOS, reference.get("record_count")
    validation = run_cli("validate", path)
    assert validation["issue_count"] == 0, validation["issues"][:5]
    run_cli("convert", path, canonical)
    reencoded = run_cli("inspect", canonical, "--detail")
    assert fields(reencoded["header"]) == fields(reference["header"])
    assert [fields(row) for row in reencoded["records"]] == [fields(row) for row in reference["records"]]

    migrated = canonical.with_name("mapped-adi.adx")
    converted = run_cli("convert", path, migrated, "--program", "Other")
    assert not converted["changes"], converted
    tree = xml(migrated)
    for schema in schemas:
        schema.assertValid(tree)
    migrated_header, migrated_values = expected_xml(tree)
    assert [(f["name"], f["value"]) for f in reference["header"]] == [
        (name, value) for name, _, value in migrated_header
    ]
    for index, (expected, actual) in enumerate(zip(reference["records"], migrated_values, strict=True)):
        assert [(f["name"], f["value"]) for f in expected] == [
            (name, value) for name, _, value in actual
        ], f"mapped ADI-to-ADX field or value mismatch on record {index}"
    return sum(len(row) for row in reference["records"])


def check_workflows(directory, strict_schema):
    source_adi = ROOT / "examples" / "field-log.adi"
    source_adx = ROOT / "examples" / "club-log.adx"
    first = directory / "field-log.adx"
    roundtrip = directory / "roundtrip.adi"
    run_cli("convert", source_adi, first)
    strict_schema.assertValid(xml(first))
    result = run_cli("convert", first, roundtrip)
    assert result["changes"] == [], result
    start = run_cli("inspect", source_adi, "--detail")
    end = run_cli("inspect", roundtrip, "--detail")
    assert [fields(row) for row in start["records"]] == [fields(row) for row in end["records"]]

    failed = directory / "should-not-exist.adi"
    loss = run_cli("convert", source_adx, failed, code=2)
    assert loss["field"] == "NOTES_INTL" and not failed.exists(), loss

    matching = run_cli("compare", source_adi, source_adx)
    assert len(matching["groups"]) == 1, matching
    conflicts = matching["groups"][0]["differences"]
    assert any(c["field"] == "RST_SENT" and c["kind"] == "Conflict" for c in conflicts), conflicts
    merged = directory / "merged.adx"
    report_file = directory / "merge.json"
    summary = run_cli("merge", source_adi, source_adx, merged, "--report", report_file)
    assert summary["output_records"] == 4, summary
    strict_schema.assertValid(xml(merged))
    report = json.loads(report_file.read_text(encoding="utf-8"))
    assert len(report["provenance"]) == 4, report
    assert any(change["action"] == "RenumberedDefinition" for change in report["header_changes"]), report
    assert "output" not in report, report

    archive = directory / "share.adx"
    share = run_cli("archive", source_adx, "--preview", "--drop", "NOTES_INTL", "--group", "band")
    assert share["selected_records"] == 2 and share["source_indices"] == [0, 1], share
    assert {"field": "NOTES_INTL", "removed": 1} in share["redacted_fields"], share
    assert "社团演示" not in json.dumps(share, ensure_ascii=False)
    run_cli("archive", source_adx, archive, "--drop", "NOTES_INTL", "--group", "band")
    strict_schema.assertValid(xml(archive))
    assert xml(archive).find(".//NOTES_INTL") is None


def check_extension_boundaries(directory, strict_schema):
    original = directory / "qualified.adx"
    original.write_text(
        '<ADX xmlns:x="http://www.w3.org/2001/XMLSchema-instance"><HEADER/><RECORDS>'
        '<RECORD><CALL>W1AW</CALL><SILENT_KEY x:nil="true"/>'
        '<APP PROGRAMID="CO: TOOL" FIELDNAME="MONITOR, NOTE" TYPE="S">value</APP>'
        '</RECORD></RECORDS></ADX>',
        encoding="utf-8",
    )
    strict_schema.assertValid(xml(original))
    assert run_cli("validate", original)["issue_count"] == 0
    repacked = directory / "normalized.adx"
    run_cli("convert", original, repacked)
    output = xml(repacked)
    strict_schema.assertValid(output)
    assert output.find(".//SILENT_KEY") is None
    assert output.find(".//APP").attrib["PROGRAMID"] == "CO: TOOL"
    assert output.find(".//APP").attrib["FIELDNAME"] == "MONITOR, NOTE"
    loss = run_cli("convert", original, directory / "unsupported-name.adi", code=2)
    assert "forbidden" in loss["message"], loss

    field_name = "APP_CO: TOOL_MONITOR, NOTE"
    archived = directory / "archive-qualified.adx"
    removed = run_cli("archive", original, archived, "--drop-field", field_name)
    assert {"field": field_name, "removed": 1} in removed["redacted_fields"], removed
    strict_schema.assertValid(xml(archived))
    assert xml(archived).find(".//APP") is None

    retained = directory / "archive-qualified-allowed.adx"
    run_cli("archive", original, retained, "--allow-field", "CALL", "--allow-field", field_name)
    strict_schema.assertValid(xml(retained))
    assert xml(retained).find(".//APP").attrib["FIELDNAME"] == "MONITOR, NOTE"


def check_app_identity_collision(directory, strict_schema):
    def write_log(path, program, field):
        path.write_text(
            '<ADX><HEADER/><RECORDS><RECORD>'
            '<QSO_DATE>20261128</QSO_DATE><TIME_ON>120000</TIME_ON>'
            '<CALL>W1AW</CALL><STATION_CALLSIGN>W1ABC</STATION_CALLSIGN>'
            '<MODE>SSB</MODE><BAND>20m</BAND>'
            f'<APP PROGRAMID="{program}" FIELDNAME="{field}" TYPE="S">same value</APP>'
            '</RECORD></RECORDS></ADX>',
            encoding="utf-8",
        )
        strict_schema.assertValid(xml(path))

    left = directory / "collision-left.adx"
    right = directory / "collision-right.adx"
    write_log(left, "FIELD_LOG", "NOTE")
    write_log(right, "FIELD", "LOG_NOTE")
    comparison = run_cli("compare", left, right)
    group, = comparison["groups"]
    assert group["kind"] == "Review", group
    candidate = group["candidates"][0]
    assert "ApplicationIdentityConflict" in candidate["review"], group
    assert candidate["application_conflicts"] == [{
        "field": "APP_FIELD_LOG_NOTE",
        "left": {"program": "FIELD_LOG", "name": "NOTE"},
        "right": {"program": "FIELD", "name": "LOG_NOTE"},
    }], candidate
    assert any(d["field"] == "APP_FIELD_LOG_NOTE" and d["kind"] == "Conflict"
               for d in group["differences"]), group

    for policy in ("preserve", "left", "right"):
        merged = directory / f"collision-merged-{policy}.adx"
        report = directory / f"collision-report-{policy}.json"
        result = run_cli("merge", left, right, merged, "--merge", policy, "--report", report)
        assert result["output_records"] == 2, result
        copy = xml(merged)
        strict_schema.assertValid(copy)
        assert [(item.get("PROGRAMID"), item.get("FIELDNAME")) for item in copy.findall(".//APP")] == [
            ("FIELD_LOG", "NOTE"), ("FIELD", "LOG_NOTE"),
        ]
        details = json.loads(report.read_text(encoding="utf-8"))
        assert details["decisions"][0]["kind"] == "KeptForReview", details
        assert [item["sources"][0]["side"] for item in details["provenance"]] == ["Left", "Right"]

    same = run_cli(
        "merge", left, left, directory / "same-app-merged.adx",
        "--report", directory / "same-app-report.json",
    )
    assert same["output_records"] == 1, same


def check_streaming(path, directory):
    a = run_cli("scan", path, "--band", "20m", "--chunk", 71)
    b = run_cli("scan", path, "--band", "20m", "--chunk", 65536)
    assert a == b, "stream result depends on chunk boundary"
    assert a["input"]["records"] == str(OFFICIAL_QSOS)
    filtered = directory / "selected.adi"
    result = run_cli("stream-export", path, filtered, "--band", "20m", "--chunk", 499)
    assert result["selected"] == a["selected"]
    output = run_cli("inspect", filtered, "--detail")
    assert str(output["record_count"]) == result["selected"]["records"]
    assert all(any(f["name"] == "BAND" and f["value"].upper() == "20M" for f in row) for row in output["records"])

    frequency_only = directory / "frequency-only.adi"
    frequency_only.write_bytes(b"<CALL:5>K1ABC<FREQ:6>14.074<MODE:3>FT8<EOR>")
    inferred = run_cli("scan", frequency_only, "--band", "20m", "--chunk", 7)
    assert inferred["selected"]["records"] == "1"
    assert inferred["input"]["bands"]["values"] == [{"value": "20M", "count": "1"}]
    assert inferred["diagnostics"][0]["record"] == "0"
    assert inferred["diagnostics"][0]["line"] == 1
    selection = run_cli("archive", frequency_only, "--band", "20m", "--preview")
    assert selection["selected_records"] == int(inferred["selected"]["records"])
    inferred_output = directory / "inferred-export.adi"
    run_cli("stream-export", frequency_only, inferred_output, "--band", "20m")
    assert b"<FREQ:6>14.074" in inferred_output.read_bytes()
    assert b"<BAND:" not in inferred_output.read_bytes()

    broken_input = directory / "truncated.adi"
    broken_input.write_bytes(path.read_bytes() + b"<CALL:8>W1")
    broken_output = directory / "partial.adi"
    report = run_cli("stream-export", broken_input, broken_output, "--chunk", 262144, code=2)
    assert report["code"] == "TruncatedValue", report
    assert not broken_output.exists()
    assert not list(directory.glob(".logharbor-*")), "transient files were not removed"


def main():
    options = argparse.ArgumentParser(description=__doc__)
    options.add_argument("--resources", type=Path, default=ROOT / "_build" / "adif-318")
    options.add_argument("--archive", type=Path, help="use an existing official archive after verification")
    options.add_argument("--adi-oracle", action="store_true", help="compare with installed adif-io 0.6.1")
    options.add_argument("--oracle-path", type=Path, help="optional dependency location for adif-io")
    args = options.parse_args()
    args.resources.mkdir(parents=True, exist_ok=True)
    archive = checked_file(args.archive, ARCHIVE) if args.archive else resource(args.resources, ARCHIVE)
    schemas = [
        etree.XMLSchema(xml(resource(args.resources, name)))
        for name in ("adx318.xsd", "adx318generic.xsd")
    ]
    with tempfile.TemporaryDirectory(prefix="verify-", dir=args.resources) as temp:
        directory = Path(temp)
        fixtures = {}
        with ZipFile(archive) as resources:
            for suffix in ("adi", "adx"):
                fixture = "ADIF_318_test_QSOs_2026_10_12." + suffix
                path = directory / fixture
                path.write_bytes(resources.read("318/tests/" + fixture))
                fixtures[suffix] = path
        adx_fields = check_adx(fixtures["adx"], directory / "canonical.adx", schemas)
        adi_fields = check_adi(fixtures["adi"], directory / "canonical.adi", schemas)
        check_workflows(directory, schemas[0])
        check_streaming(fixtures["adi"], directory)
        check_extension_boundaries(directory, schemas[0])
        check_app_identity_collision(directory, schemas[0])
        if args.adi_oracle:
            command = [sys.executable, str(ROOT / "tools" / "test_adi_oracle.py"), str(fixtures["adi"])]
            if args.oracle_path:
                command += ["--oracle-path", str(args.oracle_path)]
            subprocess.run(command, check=True, timeout=60)
    print(f"official ADI: {OFFICIAL_QSOS} QSOs, {adi_fields} field values; paired round trip")
    print(f"official ADX: {OFFICIAL_QSOS} QSOs, {adx_fields} field values; libxml2 + two ADX schemas")
    print("mapped official ADI -> ADX: 6202 records checked via libxml2 and both schemas")
    print("workflows: migration, international text rejection, club merge, provenance and archive redaction")
    print("streaming: 71/65536-byte scans agree, selective export verified, truncation rolls back")


if __name__ == "__main__":
    main()
