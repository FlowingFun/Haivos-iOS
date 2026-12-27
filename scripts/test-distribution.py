"""Check the release artifact can be provisioned without publishing a real endpoint."""
import plistlib
import runpy
import struct
import tempfile
from pathlib import Path
from zipfile import ZipFile

configure = runpy.run_path(str(Path(__file__).with_name("configure-ipa.py")))["configure"]
artifact = Path("build/Haivos.ipa")
info = "Payload/Haivos.app/Info.plist"
example = "https://example.invalid"

# Export the same opaque, full-resolution source that Xcode uses for the app.
icon = artifact.with_name("icon.png").read_bytes()
assert icon == Path("Haivos/Assets.xcassets/AppIcon.appiconset/AppIcon.png").read_bytes()
assert icon.startswith(b"\x89PNG\r\n\x1a\n") and icon[12:16] == b"IHDR"
assert struct.unpack_from(">IIBB", icon, 16) == (1024, 1024, 8, 2), "Expected a 1024px RGB icon"

with ZipFile(artifact) as archive:
    assert plistlib.loads(archive.read(info))["UILaunchStoryboardName"] == "LaunchScreen"
    assert any("/LaunchScreen.storyboardc/" in entry for entry in archive.namelist())
    assets = archive.read("Payload/Haivos.app/Assets.car")
    assert all(name in assets for name in (b"LaunchBackdrop", b"LaunchMark", b"Emblem"))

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
        primary = original["CFBundleIcons"]["CFBundlePrimaryIcon"]
        assert primary["CFBundleIconName"] == "AppIcon"
        assert any(name.startswith("Payload/Haivos.app/AppIcon") and name.endswith(".png") for name in before.namelist())
        assert not original.get("Server")
        assert plistlib.loads(after.read(info)) == dict(original, Server=example)

    try:
        configure(configured, Path(work) / "changed.ipa", "https://other.invalid")
    except ValueError:
        pass
    else:
        raise AssertionError("Existing deployment was replaced")
print("Verified release configuration, bundle contents and endpoint validation")
