"""Check the release artifact can be provisioned without publishing a real endpoint."""
import plistlib
import runpy
import tempfile
from pathlib import Path
from zipfile import ZipFile

configure = runpy.run_path(str(Path(__file__).with_name("configure-ipa.py")))["configure"]
artifact = Path("build/Haivos.ipa")
info = "Payload/Haivos.app/Info.plist"
example = "https://example.invalid"

with tempfile.TemporaryDirectory(dir=artifact.parent) as work:
    configured = Path(work) / "configured.ipa"
    for malformed in ("", "http://example.invalid", example + "?user=test", "https://me@example.invalid"):
        try:
            configure(artifact, configured, malformed)
        except ValueError:
            continue
        raise AssertionError("Invalid deployment URL was accepted")

    configure(artifact, configured, example)
    with ZipFile(artifact) as before, ZipFile(configured) as after:
        assert before.namelist() == after.namelist()
        for name in before.namelist():
            if name != info:
                assert before.read(name) == after.read(name), name
        original = plistlib.loads(before.read(info))
        assert not original.get("Server")
        assert plistlib.loads(after.read(info)) == dict(original, Server=example)

    try:
        configure(configured, Path(work) / "changed.ipa", "https://other.invalid")
    except ValueError:
        pass
    else:
        raise AssertionError("Existing deployment was replaced")
print("Verified release configuration, bundle contents and endpoint validation")
