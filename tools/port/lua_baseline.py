#!/usr/bin/env python3
"""Run the original Maker project's headless Lua tests and record a baseline.

Usage: python3 -I tools/port/lua_baseline.py [--lua .cache/bin/lua5.4] [--src ../TapTap/原版]
Writes docs/port/lua-test-baseline.json and docs/port/lua-test-baseline.md.

The original runtime embeds Lua 5.4.5, so the baseline should use the same version
(build it with tools/port/build_lua54.sh). Each test runs from the source project
root, the same way the original docs invoke them (`lua tests/<name>.lua`).
"""
import argparse, collections, json, os, re, subprocess, time

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.abspath(os.path.join(HERE, '..', '..'))
ENGINE_HINTS = re.compile(r"module '(urhox-libs|LuaScripts|cjson)[^']*' not found|global '(cache|scene_|ui|input|graphics|"
                          r"renderer|audio|fileSystem|clientCloud|Vector[23]|Color|Node|Scene|Material|Model|UI)'")


def classify(err):
    if not err:
        return 'pass'
    if ENGINE_HINTS.search(err):
        return 'needs-engine-stub'
    if 'timed out' in err:
        return 'timeout'
    return 'failing'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--lua', default=os.path.join(PROJECT, '.cache', 'bin', 'lua5.4'))
    ap.add_argument('--src', default=os.path.join(PROJECT, '..', 'TapTap', '原版'))
    ap.add_argument('--timeout', type=int, default=180)
    args = ap.parse_args()
    src = os.path.abspath(args.src)
    version = subprocess.run([args.lua, '-v'], capture_output=True, text=True).stdout.strip()
    tests = sorted(f for f in os.listdir(os.path.join(src, 'tests')) if f.endswith('.lua'))
    results = []
    for name in tests:
        start = time.time()
        try:
            proc = subprocess.run([args.lua, f'tests/{name}'], cwd=src, capture_output=True, text=True,
                                  timeout=args.timeout)
            err = '' if proc.returncode == 0 else (proc.stderr.strip() or proc.stdout.strip()[-400:] or f'exit {proc.returncode}')
        except subprocess.TimeoutExpired:
            err = f'timed out after {args.timeout}s'
        first = err.splitlines()[0] if err else ''
        first = first.split(os.path.basename(args.lua) + ': ', 1)[-1][:300]
        results.append({'test': name, 'status': classify(err), 'error': first, 'seconds': round(time.time() - start, 2)})
        print(f"{results[-1]['status']:18s} {name}")

    counts = collections.Counter(r['status'] for r in results)
    docs = os.path.join(PROJECT, 'docs', 'port')
    os.makedirs(docs, exist_ok=True)
    json.dump({'lua': version, 'source': os.path.relpath(src, PROJECT), 'results': results},
              open(os.path.join(docs, 'lua-test-baseline.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    lines = ['# 原版 Lua 规则测试基准', '',
             f'由 `tools/port/lua_baseline.py` 生成；解释器 `{version}`（与 UrhoX 运行时一致）。', '',
             '| 结果 | 数量 |', '|---|---:|']
    labels = {'pass': '通过', 'failing': '失败（断言/数据）', 'needs-engine-stub': '缺引擎桩', 'timeout': '超时'}
    for key in ('pass', 'failing', 'needs-engine-stub', 'timeout'):
        lines.append(f'| {labels[key]} | {counts.get(key, 0)} |')
    lines += ['', '## 未通过明细', '', '| 测试 | 结果 | 首行错误 |', '|---|---|---|']
    for r in results:
        if r['status'] != 'pass':
            msg = r['error'].replace('|', '\\|')
            lines.append(f"| `{r['test']}` | {labels[r['status']]} | {msg} |")
    lines += ['', '## 通过', '', ', '.join(f"`{r['test']}`" for r in results if r['status'] == 'pass')]
    open(os.path.join(docs, 'lua-test-baseline.md'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    print(dict(counts))


if __name__ == '__main__':
    main()
