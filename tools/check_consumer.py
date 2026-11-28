"""Use a new Moon workspace with an archived source tree of the current commit."""

from io import BytesIO
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def write(directory, filename, text):
    (directory / filename).write_text(text, encoding="utf-8")


def main():
    work = ROOT / "_build"
    work.mkdir(exist_ok=True)
    tracked = subprocess.run(
        ["git", "archive", "--format=zip", "HEAD"],
        cwd=ROOT,
        capture_output=True,
        check=True,
    )
    with TemporaryDirectory(prefix="consumer-", dir=work) as folder:
        workspace = Path(folder)
        library = workspace / "library"
        consumer = workspace / "consumer"
        consumer.mkdir()
        with ZipFile(BytesIO(tracked.stdout)) as snapshot:
            snapshot.extractall(library)
        write(workspace, "moon.work", 'members = ["library", "consumer"]\n')
        write(consumer, "moon.mod", '''
name = "integration/log-consumer"
version = "0.1.0"
import {
  "Bzdsrw-05/logharbor@0.1.0",
}
''')
        write(consumer, "moon.pkg", '''
import {
  "Bzdsrw-05/logharbor/adi",
  "Bzdsrw-05/logharbor/adx",
  "Bzdsrw-05/logharbor/catalog",
  "Bzdsrw-05/logharbor/exchange",
  "Bzdsrw-05/logharbor/model",
  "moonbitlang/core/debug",
}

options(is_main: true)
''')
        write(consumer, "main.mbt", '''
fn main {
  let document = @adi.parse(
    "Local consumer\\n<PROGRAMID:4>DEMO<EOH><CALL:4>W1AW<APP_DEMO_MY_NOTE:5:S>first<EOR>",
  ) catch {
    error => abort(@debug.to_string(error))
  }
  let programs = @exchange.resolve_application_names(document) catch {
    error => abort(@debug.to_string(error))
  }
  let xml = @adx.write(document, application_names=programs) catch {
    error => abort(@debug.to_string(error))
  }
  let decoded = @adx.parse_file(xml) catch {
    error => abort(@debug.to_string(error))
  }
  if @model.field_value(decoded.document.records[0], "CALL") != Some("W1AW") ||
    decoded.application_names[0].name != "MY_NOTE" ||
    @catalog.validate(decoded.document).length() != 0 {
    abort("incorrect consumer result")
  }
  println("independent consumer: W1AW and APP DEMO/MY_NOTE")
}
''')
        for target in ("js", "wasm", "wasm-gc"):
            output = subprocess.run(
                ["moon", "run", ".", "--target", target, "-q"],
                cwd=consumer,
                capture_output=True,
                text=True,
                encoding="utf-8",
                check=False,
            )
            if output.returncode:
                raise RuntimeError(f'{target}: {output.stdout}{output.stderr}')
            assert "independent consumer: W1AW and APP DEMO/MY_NOTE" in output.stdout, output.stdout
            print(target, output.stdout.strip())


if __name__ == "__main__":
    main()
