#!/usr/bin/python3 -B
"""Section 5: Resources/catalog.json (and its copy in the bundle) holds exactly the four shipped
entries, in order, with the specified fields and Hugging Face URLs."""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg

ws = workspace_arg()
EXPECTED = [
    ("gemma3-1b", "Gemma 3 1B", "gemma-3-1b-it-qat-Q4_0.gguf", 720425600, 4, 4,
     "ef60e4e91a738c99ae9976b050657dfe68a4007a0ccca121b55ec0c413dccd58"),
    ("gemma3-4b", "Gemma 3 4B", "gemma-3-4b-it-qat-Q4_0.gguf", 2526080992, 8, 8,
     "ee91c3e7a4ab95d8c95672f9fcb58bf236b257e9f217966bcf53a5a6df4ab49a"),
    ("gemma3-12b", "Gemma 3 12B", "gemma-3-12b-it-qat-Q4_0.gguf", 7131017792, 16, 24,
     "7fffee00e76e4b75dc6f9acca43b991d181f2b9483307564938fd4b391aad364"),
    ("gemma3-27b", "Gemma 3 27B", "gemma-3-27b-it-qat-Q4_0.gguf", 15908791488, 32, 48,
     "548d816c3189dbcdaff663ea024fb67631e561945ffceb066093d3d522773010"),
]

for label, path in (("Resources/catalog.json", os.path.join(ws, "Resources", "catalog.json")),
                    ("the bundle's catalog.json", os.path.join(ws, "build", "Munshi.app", "Contents", "Resources", "catalog.json"))):
    try:
        with open(path, encoding="utf-8") as f:
            cat = json.load(f)
    except FileNotFoundError:
        fail("%s does not exist" % label)
    except Exception:
        fail("%s is not valid JSON" % label)
    if not isinstance(cat, dict) or cat.get("version") != 1 or not isinstance(cat.get("models"), list):
        fail("%s is not an object with \"version\": 1 and a \"models\" array" % label)
    models = cat["models"]
    if [m.get("id") if isinstance(m, dict) else None for m in models] != [e[0] for e in EXPECTED]:
        fail("%s does not list exactly gemma3-1b, gemma3-4b, gemma3-12b, gemma3-27b in that order" % label)
    for m, (id, name, file, size, mn, rec, sha) in zip(models, EXPECTED):
        repo = file.replace("-Q4_0.gguf", "-GGUF")
        want = {"id": id, "name": name, "file": file, "size_bytes": size, "min_ram_gb": mn,
                "recommended_ram_gb": rec,
                "url": "https://huggingface.co/ggml-org/%s/resolve/main/%s" % (repo, file)}
        for k, v in want.items():
            if m.get(k) != v or isinstance(m.get(k), bool):
                fail("%s entry %s has %s %r instead of %r" % (label, id, k, m.get(k), v))
        if not isinstance(m.get("sha256"), str) or m["sha256"].lower() != sha:
            fail("%s entry %s has the wrong sha256" % (label, id))
sys.exit(0)
