"""Run python build.py to package the extension in dist/."""
import json
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(__file__).resolve().parent
src = root / "extension"
version = json.loads((src / "package.json").read_text(encoding="utf-8"))["version"]
out = root / "dist" / f"Aseprite-CC-{version}.aseprite-extension"
out.parent.mkdir(exist_ok=True)
files = ("package.json", "main.lua", "panel.lua", "smart.lua", "color.lua", "view.lua", "i18n.lua", "ru.lua")
with ZipFile(out, "w") as archive:
    for name in files:
        entry = ZipInfo(name, (2026, 12, 30, 0, 0, 0))
        entry.compress_type = ZIP_DEFLATED
        entry.external_attr = 0o100644 << 16
        archive.writestr(entry, (src / name).read_bytes())
print(out)
