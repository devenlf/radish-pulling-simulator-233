#!/usr/bin/env python3
"""列出可达 Lua 代码里用到的成员名（方法调用 / 字段读写），与 emmylua 引擎类成员求交，
得到「每个引擎类实际需要实现的成员」。输出 docs/port/engine-members.json。"""
import json, os, re, subprocess, collections, glob
HERE = os.path.dirname(os.path.abspath(__file__)); P = os.path.dirname(os.path.dirname(HERE))
reach = json.load(open(os.path.join(P, 'docs/port/lua-reach.json')))['files']
GAME = os.path.join(P, '..', 'TapTap', '原版', 'scripts'); VEND = os.path.join(P, 'runtime', 'vendor')
def path_of(k): return os.path.join(GAME, k[8:]) if k.startswith('scripts/') else os.path.join(VEND, k)

SELF = re.compile(r'\bSELF\b.*;\s*.*"([A-Za-z_][A-Za-z0-9_]*)"\s*$')
GETF = re.compile(r'\bGETFIELD\b.*;\s*.*"([A-Za-z_][A-Za-z0-9_]*)"\s*$')
SETF = re.compile(r'\bSETFIELD\b.*;\s*"([A-Za-z_][A-Za-z0-9_]*)"')
calls, gets, sets = (collections.defaultdict(collections.Counter) for _ in range(3))
for k in reach:
    out = subprocess.run([os.path.join(P, '.cache/bin/luac5.4'), '-l', '-l', '-p', path_of(k)], capture_output=True, text=True)
    if out.returncode: print('ERR', k, out.stderr[:200]); continue
    for line in out.stdout.split('\n'):
        for rx, bucket in ((SELF, calls), (GETF, gets), (SETF, sets)):
            m = rx.search(line)
            if m: bucket[m.group(1)][k] += 1

# emmylua：类 -> 字段/方法
classes = {}
for f in sorted(glob.glob(os.path.join(VEND, 'emmylua', '*.d.lua'))):
    cur = None
    for line in open(f, encoding='utf-8'):
        m = re.match(r'---@class\s+([A-Za-z0-9_]+)(?:\s*:\s*([A-Za-z0-9_, ]+))?', line)
        if m:
            cur = m.group(1); classes.setdefault(cur, {'base': (m.group(2) or '').split(',')[0].strip(), 'fields': set(), 'methods': set(), 'file': os.path.basename(f)})
            continue
        m = re.match(r'---@field\s+([A-Za-z_][A-Za-z0-9_]*)\s', line)
        if m and cur: classes[cur]['fields'].add(m.group(1)); continue
        m = re.match(r'function\s+([A-Za-z0-9_]+)[:.]([A-Za-z_][A-Za-z0-9_]*)\s*\(', line)
        if m and m.group(1) in classes: classes[m.group(1)]['methods'].add(m.group(2))

def all_members(c, kind):
    s = set()
    while c and c in classes:
        s |= classes[c][kind]; c = classes[c]['base']
    return s

used_names = set(calls) | set(gets) | set(sets)
result = {}
for c, info in classes.items():
    own_m = {n for n in info['methods'] | info['fields'] if n in used_names}
    if not own_m: continue
    entry = {}
    for n in sorted(own_m):
        entry[n] = {'call': sum(calls[n].values()), 'get': sum(gets[n].values()), 'set': sum(sets[n].values())}
    result[c] = {'base': info['base'], 'members': entry}
json.dump({'classes': result,
           'calls': {n: dict(c) for n, c in calls.items()},
           'gets': {n: sum(c.values()) for n, c in gets.items()},
           'sets': {n: sum(c.values()) for n, c in sets.items()}},
          open(os.path.join(P, 'docs/port/engine-members.json'), 'w'), ensure_ascii=False, indent=1)
print(len(result), 'classes with used members')
