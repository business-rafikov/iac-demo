"""Packs the Lambda functions. The same source always gives the same file, on every computer:
plan and apply run on different machines and must see the same checksum."""
import os
import pathlib
import zipfile

module = pathlib.Path(__file__).resolve().parent.parent / "modules" / "alarm-channel"
target = module / "function.zip"
temporary = module / f".function-{os.getpid()}.zip"
with zipfile.ZipFile(temporary, "w", zipfile.ZIP_STORED) as archive:
    for source in sorted((module / "function").glob("*.py")):
        entry = zipfile.ZipInfo(source.name, (2020, 1, 1, 0, 0, 0))
        entry.create_system = 3
        entry.external_attr = 0o644 << 16
        archive.writestr(entry, source.read_bytes())
temporary.replace(target)
