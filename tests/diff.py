#!/usr/bin/env python3
"""回归对拍脚本（F40）：把 xls2csv --json 的输出与 Excel 生成的期望 JSON 逐格比对。

期望 JSON 由 tests/gen_fixtures.ps1 用源数据写出（不依赖本解析器），
因此本脚本不需要 Excel，可在 CI 里直接跑基线文件。

用法：
  python tests/diff.py                # 用 moon run 跑全部 fixtures
  python tests/diff.py 01-types.xls   # 只跑指定样本
"""

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures"
REL_TOL = 1e-9


def run_parser(xls_path: Path) -> dict:
    cmd = [
        "moon", "run", "cmd/xls2csv", "--target", "wasm-gc", "--",
        str(xls_path), "--json",
    ]
    proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True,
                          encoding="utf-8")
    if proc.returncode != 0:
        raise RuntimeError(f"parser exit {proc.returncode}: {proc.stderr.strip()}")
    text = proc.stdout.strip()
    if not text.startswith("{"):
        raise RuntimeError(f"parser said: {text[:400]}")
    return json.loads(text)


def close_enough(a, b) -> bool:
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        if a == b:
            return True
        scale = max(abs(a), abs(b), 1.0)
        return abs(a - b) <= REL_TOL * scale
    return a == b


def compare(expected: dict, actual: dict) -> list[str]:
    problems: list[str] = []
    if expected["datemode"] != actual.get("datemode"):
        problems.append(f"datemode: want {expected['datemode']} got {actual.get('datemode')}")

    exp_sheets = expected["sheets"]
    act_sheets = actual.get("sheets", [])
    if len(exp_sheets) != len(act_sheets):
        problems.append(f"sheet count: want {len(exp_sheets)} got {len(act_sheets)}")

    for i, exp in enumerate(exp_sheets):
        if i >= len(act_sheets):
            problems.append(f"sheet[{i}] {exp['name']}: missing")
            continue
        act = act_sheets[i]
        if exp["name"] != act["name"]:
            problems.append(f"sheet[{i}] name: want {exp['name']!r} got {act['name']!r}")
        act_map = {(c["r"], c["c"]): c for c in act.get("cells", [])}
        for ec in exp.get("cells", []):
            key = (ec["r"], ec["c"])
            if key not in act_map:
                problems.append(f"{exp['name']}!R{key[0]+1}C{key[1]+1}: missing "
                                f"(want {ec['type']}={ec['value']!r})")
                continue
            ac = act_map.pop(key)
            if ac["type"] != ec["type"]:
                problems.append(f"{exp['name']}!R{key[0]+1}C{key[1]+1}: type "
                                f"want {ec['type']} got {ac['type']}")
                continue
            if not close_enough(ec["value"], ac.get("value")):
                want = ec["value"]
                got = ac.get("value")
                if isinstance(want, str) and isinstance(got, str) and want != got:
                    # 长字符串只报长度与前 20 字
                    problems.append(
                        f"{exp['name']}!R{key[0]+1}C{key[1]+1}: text len want "
                        f"{len(want)} got {len(got)}; head want {want[:20]!r} got {got[:20]!r}")
                else:
                    problems.append(f"{exp['name']}!R{key[0]+1}C{key[1]+1}: value "
                                    f"want {want!r} got {got!r}")
        for (r, c), ac in sorted(act_map.items()):
            problems.append(f"{exp['name']}!R{r+1}C{c+1}: unexpected {ac['type']}={ac.get('value')!r}")
    return problems


def main() -> int:
    targets = sys.argv[1:]
    files = sorted(FIXTURES.glob("*.xls"))
    if targets:
        files = [f for f in files if f.name in targets]
    if not files:
        print("no fixtures found")
        return 1
    failed = 0
    for xls in files:
        exp_path = xls.with_suffix("").with_suffix(".expected.json")
        if not exp_path.exists():
            print(f"SKIP {xls.name}: no {exp_path.name}")
            continue
        expected = json.loads(exp_path.read_text(encoding="utf-8"))
        try:
            actual = run_parser(xls)
        except Exception as exc:  # noqa: BLE001
            print(f"FAIL {xls.name}: {exc}")
            failed += 1
            continue
        problems = compare(expected, actual)
        if problems:
            failed += 1
            print(f"FAIL {xls.name}: {len(problems)} problem(s)")
            for p in problems[:20]:
                print("   " + p)
        else:
            cells = sum(len(s.get("cells", [])) for s in expected["sheets"])
            print(f"OK   {xls.name}: {len(expected['sheets'])} sheet(s), {cells} cell(s)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())