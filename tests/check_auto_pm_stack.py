"""Check an isolated Auto PM build against effective file providers and PM attachment."""
import argparse
import json
import re
from collections import defaultdict
from pathlib import Path

from check_auto_pm import ROOT, text


def resolve(roots, directory):
    files = {}
    for position, root in enumerate(roots):
        if position:
            meta = json.loads(text(root / ".metadata/metadata.json"))
            for item in meta.get("game_custom_data", {}).get("replace_paths", []):
                prefix = item.replace("\\", "/").strip("/")
                if (directory + "/").startswith(prefix + "/"):
                    files.clear()
        for path in (root / directory).glob("*.txt"):
            files[path.name.lower()] = position, path
    return sorted(files.values(), key=lambda x: (x[0], x[1].name.lower()))


def blocks(data):
    # Preserve repeated keys and ignore comments, quoted strings and nested fields.
    token = re.compile(r'#[^\n]*|"(?:\\.|[^"\\])*"|[{}=]|[^\s{}=#"]+')
    depth = 0
    previous = key = ""
    for match in token.finditer(data):
        item = match[0]
        if item.startswith("#"):
            continue
        if item == "{":
            if not depth:
                start = match.end()
            depth += 1
        elif item == "}":
            depth -= 1
            assert depth >= 0
            if not depth:
                yield key, data[start:match.start()]
                key = ""
        elif not depth and item == "=":
            key = previous
        previous = item
    assert not depth


def database(roots, name, field=None, prefix=None):
    result = {}
    for _, path in resolve(roots, "common/" + name):
        for raw, body in blocks(text(path)):
            op, _, key = raw.rpartition(":")
            if op == "INJECT":
                if key not in result:
                    continue
            else:
                result[key] = []
            if field:
                for attr, seq in blocks(body):
                    if attr == field:
                        for value in re.findall(r"\b" + prefix + r"[\w-]+", re.sub("#[^\n]*", "", seq)):
                            if value not in result[key]:
                                result[key].append(value)
    return result


def check(root, roots):
    buildings = database(roots, "buildings", "production_method_groups", "pmg_")
    groups = database(roots, "production_method_groups", "production_methods", "pm_")
    methods, goods = database(roots, "production_methods"), database(roots, "goods")
    report = text(root / "TECHRES_AUTO_PM_COVERAGE.md")
    for db, name, provider in re.findall(r"- `([^/]+)/([^`]+)` from `([^`]+)`", report):
        actual = {p.name: roots[i].name for i, p in resolve(roots, "common/" + db)}
        assert actual.get(name) == provider, (db, name, provider, actual.get(name))
    parts = [text(path) for path in (root / "common").glob("scripted_*/*generated_auto_pm*.txt")]
    assert len(parts) == 3
    generated = "\n".join(parts)
    for pattern, data in [(r"\bsg:([\w-]+)", goods),
                          (r"\b(?:has_active_production_method|production_method)\s*=\s*(pm_[\w-]+)", methods),
                          (r"\b(?:building_type|is_building_type)\s*=\s*(building_[\w-]+)", buildings)]:
        missing = set(re.findall(pattern, generated)) - data.keys()
        assert not missing, missing

    edges = re.findall(r'FFPA_PM\|(UP|DOWN)_CANDIDATE\|t\d+\|([^|]+)\|([^|]+)\|([^|]+)->([^"]+)"', generated)
    assert edges
    for direction, building, group, start, end in edges:
        assert group in buildings[building], (building, group)
        chain = groups[group]
        assert chain.index(end) - chain.index(start) == (1 if direction == "UP" else -1), (group, start, end)

    replacements = set(re.findall(r"(?m)^REPLACE:(\w+) =", generated))
    assert len(replacements) == 40
    definitions = defaultdict(list)
    for position, path in resolve(roots, "common/scripted_effects"):
        if roots[position] == ROOT:
            continue
        for key in re.findall(r"(?m)^\s*((?:\w+:)?zw_effect_[\w-]+)\s*=\s*\{", text(path)):
            if key.split(":")[-1] in replacements:
                definitions[key.split(":")[-1]].append((position, key))
    for key in replacements:
        providers = definitions[key]
        assert len(providers) == 1 and providers[0][1] == key, (key, providers)
        if ROOT in roots:
            assert providers[0][0] < roots.index(ROOT)
    print(f"{len(edges)} final PM chains, goods, building references and 40 replacement targets OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--game-root", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--load-order", type=Path)
    mode.add_argument("--standalone-workshop", type=Path)
    args = parser.parse_args()
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    if args.load_order:
        mods = [Path(m["path"]) for m in json.loads(text(args.load_order))["enabledMods"]]
        assert ROOT in mods
    else:
        mods = [args.standalone_workshop / name for name in ("3472248460", "3353797125", "3344726320")]
    check(args.root, [args.game_root, *mods])
