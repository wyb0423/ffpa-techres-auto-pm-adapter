"""Offline checks of generated PM selectors and the actual state repair effect."""
import argparse
import csv
import hashlib
import json
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools"
TOKEN = re.compile(r'"[^"]*"|[{}]|>=|=|[^\s{}=<>]+')


def text(path):
    return path.read_text(encoding="utf-8-sig")


def parse_repair(script):
    """Parse the deliberately small Clausewitz subset emitted for state repair."""
    body = script.split("ffpa_reconcile_auto_pm_state = {", 1)[1].split("\n}", 1)[0]
    tokens = iter(TOKEN.findall(body + "\n}"))

    def block():
        result = []
        while (key := next(tokens)) != "}":
            op, value = next(tokens), next(tokens)
            assert op == (">=" if key in ("amount", "level") else "="), (key, op)
            result.append((key, block() if value == "{" else value))
        return result

    tree = block()
    assert next(tokens, None) is None
    return tree


def reconcile(tree, flags, buildings, month=4):
    """Only evaluate repair, never try to predict prices or AI decisions."""
    def check(pair):
        key, v = pair
        if key == "has_variable":
            return v in flags
        if key == "month":
            return month == int(v)
        if key == "any_scope_building":
            assert v[0][0] == "is_building_type" and v[1] == ("level", "1")
            return v[0][1] in buildings
        if key == "AND":
            return all(map(check, v))
        if key == "OR":
            return any(map(check, v))
        if key in ("NOT", "NOR"):
            assert key == "NOR" or len(v) == 1
            return not any(map(check, v))
        if key == "calc_true_if":
            assert v[0] == ("amount", "2")
            return sum(map(check, v[1:])) >= 2
        raise AssertionError(key)

    def run(body):
        taken = False
        for key, v in body:
            if key in ("if", "else_if"):
                assert v[0][0] == "limit"
                if key == "if" or not taken:
                    taken = all(map(check, v[0][1]))
                    if taken:
                        run(v[1:])
            elif key == "set_variable":
                if isinstance(v, str):
                    flags[v] = 1
                else:
                    flags[dict(v)["name"]] = int(dict(v)["value"])
            elif key == "remove_variable":
                del flags[v]
            elif key != "debug_log":
                raise AssertionError(key)

    run(tree)


def replay(tree, registry, active):
    # Fixtures retain same-state concurrency, phase, counters and group markers.
    snapshots, ids = set(), set()
    checks = Counter()
    for line in text(ROOT / "tests/auto_pm_cases.jsonl").splitlines():
        case = json.loads(line)
        snapshots.add(case["sample"])
        flags = {"ffpa_ap_" + key: 1 for key in case["history"]}
        checks["group"] += len(flags)
        buildings, absent = set(), set()
        for phase, slot, work, group, months, baseline, ok, bad, status in case["tasks"]:
            row = registry[slot]
            assert (row["Workflow"], row["GroupId"]) == (work, group)
            ids.add(slot)
            checks[phase] += 1
            checks[status] += 1
            prefix = f"ffpa_ap_{work}_"
            flags[prefix + phase] = flags[f"ffpa_{phase}_{slot}"] = 1
            flags[prefix + phase + "_months"] = months
            for key, value in (("baseline", baseline), ("success_checks", ok), ("failure_checks", bad)):
                if value is not None:
                    flags[prefix + key] = value
            if status != "missing":
                buildings.add(row["Building"])
            if status == "missing" or slot not in active:
                absent.add((prefix, f"ffpa_{phase}_{slot}"))
        expected = {k: v for k, v in flags.items()
                    if not any(k == flag or k.startswith(pre) for pre, flag in absent)}
        reconcile(tree, flags, buildings)
        assert {k: v for k, v in flags.items() if not k.startswith("ffpa_ap_checked_")} == expected, case
        first = flags.copy()
        reconcile(tree, flags, buildings, month=0)
        assert flags == first
    assert len(snapshots) == 11 and len(ids) == 127
    assert checks == dict(pending=182, trial=215, group=3269, active=395, missing=1, external=1)
    print("11 snapshots, 397 workflows and 3269 group markers passed")


def negative_controls(tree, registry, active):
    def run(flags, buildings):
        expected = {"ffpa_ap_b059_manual_lock": 1, "ffpa_ap_b059_g0208_cooldown": 1,
                    "ffpa_ap_b012_g0045_last_down": 1, "ffpa_auto_pm_resources": 1}
        state = expected | flags
        reconcile(tree, state, buildings)
        assert expected.items() <= state.items()
        return {k: v for k, v in state.items() if k not in expected and not k.startswith("ffpa_ap_checked_")}

    building = {"building_railway"}
    trial = {"ffpa_ap_b059_trial": 1, "ffpa_trial_t1571": 1, "ffpa_ap_b059_trial_months": 0}
    zero = trial | {"ffpa_ap_b059_baseline": 0}
    assert run(zero, building) == zero
    assert not run(trial, building)  # missing baseline is not zero
    assert not run(zero, set())
    assert not run({"ffpa_ap_b059_trial": 1}, building)
    assert not run({"ffpa_pending_t1571": 1}, building)
    assert not run(zero | {"ffpa_trial_t1588": 1}, building)
    assert not run(zero | {"ffpa_ap_b059_pending": 1}, building)
    missing_month = {"ffpa_pending_t1571": 1, "ffpa_ap_b059_pending": 1}
    assert run(missing_month, building) == missing_month | {"ffpa_ap_b059_pending_months": 0}
    retired = next(t for t, r in registry.items() if r["Workflow"] == "b059" and t not in active)
    assert run(zero | {"ffpa_pending_" + retired: 1}, building) == zero
    for t in ["t1079", "t1080", "t1081", "t1082"]:
        assert t not in active
        r = registry[t]
        for phase in ("pending", "trial"):
            assert not run({"ffpa_" + phase + "_" + t: 1,
                            "ffpa_ap_" + r["Workflow"] + "_" + phase: 1}, {r["Building"]})


def verify(root):
    def script(name):
        path = root / "common" / ("scripted_triggers" if name == "triggers" else "scripted_effects")
        path /= f"ffpa_generated_auto_pm_{name}.txt"
        assert path.read_bytes().startswith(b"\xef\xbb\xbf")
        data = text(path)
        assert data.count("{") == data.count("}")
        # Auto-Apply's copied manager bodies include two empty scope blocks.
        assert not re.search(r"state = \{\s*\}", data.partition("\nREPLACE:")[0])
        keys = re.findall(r"(?m)^([\w:-]+)\s*=", data)
        assert len(set(keys)) == len(keys)
        return data

    effects, trials, triggers = map(script, ("effects", "trials", "triggers"))
    report = text(root / "TECHRES_AUTO_PM_COVERAGE.md")
    profile = re.search(r"Generation profile: (\w+)", report)[1]
    assert profile in ("standalone", "playset")
    registry = {r["Transition"]: r for r in csv.DictReader(text(TOOLS / "auto_pm_ids.csv").splitlines())}
    legacy = text(TOOLS / "auto_pm_legacy_prices.csv")
    assert hashlib.sha256(legacy.encode()).hexdigest() == "028122dbc62c7aaef7ed08c3dd9cf25859684197c3142e998a99ab5b34cad880"
    prices = {r["Transition"]: r for r in csv.DictReader(legacy.splitlines()) if r[profile.title()] == "1"}
    assert len(prices) == (22 if profile == "playset" else 107)
    assert effects.count("\nREPLACE:") == 40
    active, edges = set(), set()
    previous = 0
    for item in re.finditer(r'FFPA_PM\|(UP|DOWN)_CANDIDATE\|(t\d+)\|([^|]+)\|([^|]+)\|([^|"]+)->([^"]+)"', effects):
        direction, slot, building, group, source, target = item.groups()
        row = registry[slot]
        assert slot not in active
        assert (direction.lower(), building, group, source, target) == tuple(
            row[k] for k in ("Direction", "Building", "Pmg", "Previous", "Candidate")
        ), slot
        assert direction == "UP" or row["Kind"] == "production"
        selector = effects[previous:item.start()]
        previous = item.end()
        key = "ffpa_ap_" + row["Workflow"]
        assert f"set_variable = {key}_pending" in selector
        assert f"set_variable = ffpa_pending_{slot}" in selector
        assert f"{key}_{row['GroupId']}_cooldown" in selector
        assert (f"set_variable = {key}_pricing_v2" in selector) == (slot in prices)
        assert f"has_active_production_method = {source}" in selector
        assert f"production_method = {target}" in selector
        active.add(slot)
        edges.add((direction, building, group, source, target))

    assert len(active) == (1459 if profile == "playset" else 1506)
    assert all(("UP", b, g, y, x) in edges for d, b, g, x, y in edges if d == "DOWN")
    assert sum(registry[t]["Building"] == "building_explosives_factory" and
               registry[t]["Kind"] == "production" for t in active) == 6
    assert set(prices) <= active
    for phase in ("pending", "trial"):
        matches = re.findall(r"limit = \{ state = \{ has_variable = ffpa_" + phase + r"_(t\d+) \} \}", trials)
        assert len(matches) == len(active) and set(matches) == active
    assert trials.count("FFPA_PM|TRIAL_START|") == len(active)
    # These two exact log payloads were interpreted as localization in 1.15.3.
    # Keep the machine-readable part intact, including the PM pair and reason.
    for slot, data, stage, tail in (
        ("t0388", effects, "UP_CANDIDATE", "{Previous}->{Candidate}"),
        ("t0456", trials, "EVAL_FAIL", "UP|EARNINGS"),
    ):
        row = registry[slot]
        message = f"FFPA_PM|{stage}|{slot}|{row['Building']}|{row['Pmg']}|" + tail.format(**row)
        assert f'debug_log = "{message}"' not in data
        assert data.count(f'debug_log = "trace {message}"') == int(slot in active)
    repair, monthly = trials.split("\nffpa_update_auto_pm_trials = {")
    assert monthly.index("every_scope_state = { ffpa_reconcile_auto_pm_state = yes }") < monthly.index("every_scope_building")
    # Every inactive and retired slot is cleanup-only. No other building may clear it.
    blocks = re.split(r"(?m)^\tif = \{\n\t\tlimit = \{ OR = \{\n\t\t\thas_variable = ffpa_ap_(b\d+)_pending", repair)[1:]
    assert len(blocks) == 2 * len({r["Workflow"] for r in registry.values()})
    removed = set()
    for wk, body in zip(blocks[::2], blocks[1::2]):
        for phase, t in re.findall(r"remove_variable = ffpa_(pending|trial)_(t\d+)", body):
            assert registry[t]["Workflow"] == wk
            assert (phase, t) not in removed
            removed.add((phase, t))
    assert len(removed) == 2 * len(registry)
    assert "activate_production_method" not in repair
    assert not re.search(r"remove_variable = ffpa_ap_b\d+_(g\d+|manual_lock)", repair)
    assert "ffpa_auto_pm_productivity_improved" in triggers
    assert "COUNTER_REPAIR" in monthly and "EXTERNAL_CANCEL" in monthly

    # The marker belongs to a specific live workflow and is removed on every exit.
    pending = re.split(r"limit = \{ state = \{ has_variable = ffpa_pending_(t\d+) \} \}", monthly)[1:]
    for t, block in zip(pending[::2], pending[1::2]):
        clause = block.split("change_variable", 1)[0]
        key = "ffpa_ap_" + registry[t]["Workflow"]
        assert (key + "_pricing_v2" in clause) == (t in prices)
        if t in prices:
            mode = "has_variable = " + key + "_pricing_v2"
            assert f"NOT = {{ {mode} }}" in clause and clause.count(mode) == 2
            assert "remove_variable = " + key + "_pricing_v2" in repair
            old = clause.split(mode)[1]
            assert set(re.findall(r"sg:([\w-]+)", old)) == {
                good for field in ("Inputs", "Outputs", "PressureInputs", "ReducedOutputs")
                for good in prices[t][field].split("+") if good
            }, t
            assert all("has_variable = " + gate in old for gate in prices[t]["Gate"].split("+"))
    live_trials = re.split(r"limit = \{ state = \{ has_variable = ffpa_trial_(t\d+) \} \}", monthly)[1:]
    for t, block in zip(live_trials[::2], live_trials[1::2]):
        row = registry[t]
        key = row["Workflow"]
        assert "has_active_production_method = " + row["Candidate"] + " " in block
        assert f"FFPA_PM|EXTERNAL_CANCEL|{t}|" in block
        assert f"ffpa_ap_{key}_manual_lock value = 1 months = ffpa_auto_pm_manual_lock_months" in block
        assert f"ffpa_clear_auto_pm_workflow_{key} = yes" in block
        if row["Kind"] != "production":
            assert f"FFPA_PM|KEEP_NO_ROLLBACK|{t}|" in block
            assert f"FFPA_PM|ROLLBACK|{t}|" not in block
            assert f"FFPA_PM|EMERGENCY_ROLLBACK|{t}|" not in block
        if t in prices:
            # Only the unversioned branch may apply the released emergency basket.
            legacy = prices[t]["Emergency"]
            marker = "NOT = { has_variable = ffpa_ap_" + key + "_pricing_v2 } OR = {"
            assert (marker in block) == bool(legacy), t
            if legacy:
                old = block.split(marker, 1)[1].split("} }", 1)[0]
                assert re.findall(r"sg:([\w-]+)", old) == legacy.split("+"), t
    tree = parse_repair(trials)
    replay(tree, registry, active)
    negative_controls(tree, registry, active)
    print(profile, len(active), "active transitions,", len(prices), "legacy price policies OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT, help="isolated generator output or repository")
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    verify(parser.parse_args().root)
