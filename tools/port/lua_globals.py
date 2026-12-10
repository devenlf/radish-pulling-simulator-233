#!/usr/bin/env python3
"""用 luac 字节码列出可达 Lua 文件读取/写入的全局名：只读不写的就是引擎（或标准库）提供的。"""
import json, os, re, subprocess, collections
HERE = os.path.dirname(os.path.abspath(__file__)); P = os.path.dirname(os.path.dirname(HERE))
reach = json.load(open(os.path.join(P, 'docs/port/lua-reach.json')))['files']
GAME = os.path.join(P, '..', 'TapTap', '原版', 'scripts'); VEND = os.path.join(P, 'runtime', 'vendor')
def path_of(k): return os.path.join(GAME, k[8:]) if k.startswith('scripts/') else os.path.join(VEND, k)
GET = re.compile(r'GETTABUP\s+\S+\s+\S+\s+\S+.*;\s*_ENV\s+"([^"]+)"')
SET = re.compile(r'SETTABUP\s+\S+\s+\S+\s+\S+.*;\s*_ENV\s+"([^"]+)"')
reads = collections.defaultdict(collections.Counter); writes = set()
for k in reach:
    out = subprocess.run([os.path.join(P, '.cache/bin/luac5.4'), '-l', '-l', '-p', path_of(k)], capture_output=True, text=True)
    if out.returncode: print('ERR', k, out.stderr[:200]); continue
    for line in out.stdout.split('\n'):
        m = GET.search(line)
        if m: reads[m.group(1)][k] += 1
        m = SET.search(line)
        if m: writes.add(m.group(1))
STD = set('assert collectgarbage dofile error getmetatable ipairs load loadfile next pairs pcall print rawequal rawget rawlen rawset require select setmetatable tonumber tostring type xpcall _G _VERSION coroutine debug io math os package string table utf8 warn'.split())
engine = {g: dict(c) for g, c in reads.items() if g not in writes and g not in STD}
res = sorted(((g, sum(c.values()), len(c)) for g, c in engine.items()), key=lambda x: -x[1])
json.dump({'engineGlobals': {g: engine[g] for g, _, _ in res}, 'luaDefined': sorted(writes)}, open(os.path.join(P, 'docs/port/lua-globals.json'), 'w'), ensure_ascii=False, indent=1)
print(len(res), 'engine globals'); print(' '.join(f'{g}:{n}/{f}' for g, n, f in res))
