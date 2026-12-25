#!/usr/bin/env python3
# 只讀檢查上游模型的原始 SHA-256、大小與 metadata；不下載或變更模型。
import argparse, hashlib, json, sys
from pathlib import Path

PINS = {
    "coremldata.bin": (624, "67013a35e44fbab1bbe27bd0a67b667862383cee5b37a48dd0fc04bdc09e3419"),
    "analytics/coremldata.bin": (243, "8d5e66c481518de6bd597b7d5f23b1d8dfbd8fe351fbcdaa24ad75324c574b34"),
    "weights/weight.bin": (87197248, "9c87e9ecfca2f1cc471199bdd6403b23370f9393e7ded86f0b2668cbd790669f"),
}
def inspect_file(path, expected):
    if not path.is_file(): return "missing"
    with path.open("rb") as stream:
        head = stream.read(128)
        if head.startswith(b"version https://git-lfs.github.com/spec/v1"): return "lfs-pointer"
        if path.stat().st_size != expected[0]: return "size-mismatch"
        digest = hashlib.sha256(head)
        for block in iter(lambda: stream.read(1 << 20), b""): digest.update(block)
    return "verified" if digest.hexdigest() == expected[1] else "sha256-mismatch"

def inventory(root, target):
    model = root / "Resources/Models/FacePrintArcFace.mlmodelc"
    meta = json.loads((model / "metadata.json").read_text())[0]
    minimum = meta["availability"]["macOS"]
    version = lambda s: tuple(map(int, s.split(".")))
    files = {name: inspect_file(model / name, pin) for name, pin in PINS.items()}
    anti = root / "Models/AntiSpoofLiveness"
    anti_present = (anti / "manifest.json").is_file() and (anti / "AntiSpoofLiveness.mlpackage/Manifest.json").is_file()
    return {"target": target, "minimum_model_os": minimum, "specification_version": meta["specificationVersion"],
            "model_input": meta["inputSchema"], "model_output": meta["outputSchema"],
            "arcface_files": files, "anti_spoof_files_present_not_verified": anti_present,
            "original_model_os_compatible": version(target) >= version(minimum),
            "original_model_preflight": all(v == "verified" for v in files.values()) and anti_present and version(target) >= version(minimum)}

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--target", default="12.0", choices=["12.0", "15.0"])
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()
    report = inventory(args.root, args.target)
    print(json.dumps(report, ensure_ascii=False, indent=2))
    if args.strict and not report["original_model_preflight"]: sys.exit(2)
