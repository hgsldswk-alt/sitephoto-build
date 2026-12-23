"""xcresult attachments are authoritative; simulator test runner cannot always write host SHOTS_DIR."""
import json
import pathlib
import re
import shutil
import subprocess
import sys

LANGUAGES = ("en", "zh-Hans", "zh-Hant", "ja", "de")
STORE_SHOTS = ("01-walls", "02-merge", "03-site", "04-report", "05-pro")
STATE_SHOTS = ("first", "before", "compare", "no-gps", "new-site", "archived")
EXPECTED = {f"store-{lang}-{shot}" for lang in LANGUAGES for shot in STORE_SHOTS}
EXPECTED.update(f"paid-{index:02d}-state-{state}" for index, state in enumerate(STATE_SHOTS, 1))
EXPECTED.add("paid-01-paywall")
EXPECTED.add("paid-07-kokuban-ja")

result, output = sys.argv[1:3]
folder = pathlib.Path(output)
folder.mkdir(parents=True, exist_ok=True)
subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                "--output-path", str(folder)], check=True)

manifest_path = folder / "manifest.json"
exported = set()
if manifest_path.is_file():
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    PAID = r"paid-\d{2}-[a-z-]+"
    shot_name = re.compile(rf"^(store-(?:zh-Hans|zh-Hant|en|ja|de)-\d{{2}}-[a-z-]+|{PAID})(?=[_.]|$)")
    for test in manifest:
        for attachment in test["attachments"]:
            match = shot_name.match(attachment.get("suggestedHumanReadableName", ""))
            source = folder / attachment["exportedFileName"]
            if match and match[1] in EXPECTED and source.suffix.lower() == ".png":
                target = folder / (match[1] + ".png")
                if source.resolve() != target.resolve():
                    shutil.copy2(source, target)
                exported.add(match[1])

review = folder / "paid-01-paywall.png"
if "paid-01-paywall" in exported:
    target = folder / "\u622a\u56fe/en/paywall.png"
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(review, target)
missing = EXPECTED - exported
if missing:
    sys.exit("界面测试缺少截图：" + ", ".join(sorted(missing)))
print(f"已导出 {len(exported)} 张界面测试截图到 {folder}")
