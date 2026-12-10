#!/usr/bin/env python3
"""Lua 可达文件：从 scripts/main.lua 出发，跨游戏脚本、urhox-libs、LuaScripts 解析 require。
输出 docs/port/lua-reach.json（文件列表 + 动态 require 位置），供打包脚本和 shim 覆盖检查使用。"""
import json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
P = os.path.dirname(os.path.dirname(HERE))
GAME = os.path.join(P, '..', 'TapTap', '原版', 'scripts')
ROOTS = [('scripts/', GAME), ('', os.path.join(P, 'runtime', 'vendor'))]
EXTRA_DYNAMIC = {
    # 拔萝卜：唯一的动态 require 在 sdk/GameAlgo.lua（233 版关闭 GameAlgo，不打包 sdk/）
}
REQ = re.compile(r'''require\s*\(?\s*(["'])([^"']+)\1''')
DYN = re.compile(r'''require\s*\(\s*[^"'\s)]''')

def strip_comments(s):
    s = re.sub(r'--\[(=*)\[.*?\]\1\]', '', s, flags=re.S)
    return re.sub(r'--[^\n]*', '', s)

def resolve(name):
    rel = name.replace('.', '/')
    for prefix, base in ROOTS:
        for cand in (rel + '.lua', rel + '/init.lua'):
            if os.path.isfile(os.path.join(base, cand)):
                return prefix + cand
    return None

def path_of(key):
    for prefix, base in ROOTS:
        if prefix and key.startswith(prefix):
            return os.path.join(base, key[len(prefix):])
    return os.path.join(ROOTS[1][1], key)

seen, missing, dynamic = {}, {}, {}
stack = ['scripts/main.lua']
while stack:
    key = stack.pop()
    if key in seen:
        continue
    src = strip_comments(open(path_of(key), encoding='utf-8').read())
    deps = [m.group(2) for m in REQ.finditer(src)] + EXTRA_DYNAMIC.get(key, [])
    seen[key] = deps
    for line_no, line in enumerate(src.split('\n'), 1):
        if DYN.search(line):
            dynamic.setdefault(key, []).append(line_no)
    for d in deps:
        r = resolve(d)
        if r is None:
            missing.setdefault(d, []).append(key)
        elif r not in seen:
            stack.append(r)

out = {'files': sorted(seen), 'missing': missing, 'dynamicRequireLines': dynamic}
json.dump(out, open(os.path.join(P, 'docs', 'port', 'lua-reach.json'), 'w'), ensure_ascii=False, indent=1)
lines = sum(open(path_of(k), encoding='utf-8').read().count('\n') for k in seen)
print(f'files={len(seen)} lines={lines}')
print('urhox:', len([k for k in seen if k.startswith('urhox-libs/')]), 'LuaScripts:', [k for k in seen if k.startswith('LuaScripts/')])
print('missing:', json.dumps(missing, ensure_ascii=False))
print('dynamic:', {k: v for k, v in dynamic.items() if not k.startswith('scripts/')})
