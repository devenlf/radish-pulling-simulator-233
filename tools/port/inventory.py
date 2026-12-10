#!/usr/bin/env python3
"""Inventory the live Lua modules and runtime assets of the original Maker project.

Usage: python3 -I tools/port/inventory.py [--src ../TapTap/原版]
Writes docs/port/inventory.json and docs/port/inventory.md.

Asset usage is derived statically, in three confidence levels:
  exact      - a Lua string literal names the file
  linked     - referenced from a used material/prefab/json/xml file
  composite  - the path is assembled at runtime; its bundle id and runtime
               variant both occur in live Lua code
Everything else under the Maker build roots is reported as unreferenced.
"""
import argparse, collections, fnmatch, json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.abspath(os.path.join(HERE, '..', '..'))

# require() targets that are computed at runtime in the original code.
DYNAMIC_REQUIRES = {
    # 拔萝卜：唯一的动态 require 在 sdk/GameAlgo.lua（233 版关闭 GameAlgo）
}
ENGINE_API = re.compile(
    r'scene_|Scene\(|Node\(|CreateChild|CreateComponent|cache:|Vector[23]|Quaternion|Color\(|UI\.|nvg|input:|'
    r'graphics|renderer|Material|Model|Texture|SubscribeToEvent|audio:|SoundSource|ui\.root|IntVector2')
TEXT_ASSETS = ('.xml', '.json', '.prefab', '.lodgroup', '.material')
ASSET_REF = re.compile(r'[\w./@ -]+?\.(?:mdl|png|jpe?g|webp|xml|json|ani|dds|ktx|tga|wav|ogg|mp3|prefab|lodgroup|glsl|hlsl|npz)\b',
                       re.IGNORECASE)


def lua_tokens(text):
    """Yield (kind, value) for string literals and comments of a Lua source."""
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith('--', i):
            m = re.match(r'--\[(=*)\[', text[i:])
            if m:
                end = text.find(']' + m.group(1) + ']', i)
                i = n if end < 0 else end + len(m.group(1)) + 2
            else:
                end = text.find('\n', i)
                i = n if end < 0 else end
            continue
        m = re.match(r'\[(=*)\[', text[i:]) if c == '[' else None
        if m:
            end = text.find(']' + m.group(1) + ']', i)
            stop = n if end < 0 else end
            yield 'string', text[i + len(m.group(0)):stop]
            i = stop + len(m.group(1)) + 2
            continue
        if c in '"\'':
            j, buf = i + 1, []
            while j < n and text[j] != c and text[j] != '\n':
                if text[j] == '\\' and j + 1 < n:
                    buf.append(text[j:j + 2]); j += 2
                else:
                    buf.append(text[j]); j += 1
            yield 'string', ''.join(buf)
            i = j + 1
            continue
        i += 1


def load_ignores(src):
    settings = json.load(open(os.path.join(src, '.project', 'settings.json'), encoding='utf-8'))
    return [p[3:] if p.startswith('../') else p for p in settings['build']['asset_ignores']]


def ignored(rel, patterns):
    for p in patterns:
        if '*' in p:
            if fnmatch.fnmatch(rel, p) or fnmatch.fnmatch(rel, p.replace('**/', '')):
                return True
        elif rel == p or rel.startswith(p + '/'):
            return True
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', default=os.path.join(PROJECT, '..', 'TapTap', '原版'))
    args = ap.parse_args()
    src = os.path.abspath(args.src)
    scripts = os.path.join(src, 'scripts')

    # ---- Lua modules -------------------------------------------------------
    req = re.compile(r'''require\s*\(?\s*["']([^"']+)["']''')
    def mod_path(mod):
        rel = mod.replace('.', '/') + '.lua'
        return rel if os.path.exists(os.path.join(scripts, rel)) else None
    texts, seen, stack, external = {}, set(), ['main.lua'], collections.Counter()
    while stack:
        rel = stack.pop()
        if rel in seen:
            continue
        seen.add(rel)
        text = open(os.path.join(scripts, rel), encoding='utf-8', errors='replace').read()
        texts[rel] = text
        for mod in req.findall(text) + DYNAMIC_REQUIRES.get(rel, []):
            p = mod_path(mod)
            if p:
                stack.append(p)
            else:
                external[mod] += 1
    all_lua = sorted(os.path.relpath(os.path.join(d, f), scripts) for d, _, fs in os.walk(scripts)
                     for f in fs if f.endswith('.lua'))
    modules = []
    for rel in sorted(seen):
        text = texts[rel]
        modules.append({'path': rel, 'lines': text.count('\n') + 1,
                        'engine': bool(ENGINE_API.search(text)), 'saveMigration': rel.startswith('game/save/')})
    unreachable = [p for p in all_lua if p not in seen]

    # ---- Assets ------------------------------------------------------------
    patterns = load_ignores(src)
    index = {}
    for root_name in ('assets', 'scripts'):
        root = os.path.join(src, root_name)
        for d, dirs, fs in os.walk(root):
            dirs[:] = [x for x in dirs if x != '__pycache__']
            for f in fs:
                if f.endswith('.meta') or f == '.DS_Store' or f.endswith('.lua') or f.endswith('.py'):
                    continue
                full = os.path.join(d, f)
                rel_proj = os.path.relpath(full, src)
                if ignored(rel_proj, patterns):
                    continue
                index[os.path.relpath(full, root)] = {'size': os.path.getsize(full), 'root': root_name}
    lower = {k.lower(): k for k in index}

    literals = set()
    for text in texts.values():
        for kind, value in lua_tokens(text):
            literals.add(value)
    live_lua_text = '\n'.join(texts.values())

    used = {}
    def mark(rel, how):
        if rel in index and rel not in used:
            used[rel] = how
            return True
        return False

    for lit in literals:
        key = lit.strip().lstrip('/')
        if key in index:
            mark(key, 'exact')
        elif key.lower() in lower:
            mark(lower[key.lower()], 'exact')

    # Composite paths: a bundle directory counts as live when its id occurs in live
    # Lua; inside it, a runtime variant dir counts when its name occurs in live Lua.
    # Bundles: model/hyper3d/<id>/<variant>/..., model/tripo/<group>/<id>/<variant>/...,
    # model/<id>/... for everything else.
    bundles = collections.defaultdict(list)
    for rel in index:
        parts = rel.split('/')
        if len(parts) >= 4 and parts[0] == 'model':
            bundles['/'.join(parts[:3] if parts[1] in ('hyper3d', 'tripo') else parts[:2])].append(rel)
        elif len(parts) >= 3 and parts[0] == 'model':
            bundles['/'.join(parts[:2])].append(rel)
    def id_variants(name):
        base = re.sub(r'^((evo|god|dark|fish|dish)[-_]|(fsh|chr|kit|pnd|bst)\d+-)', '', name)
        base = re.sub(r'-v\d+(-\d{8}(-[a-z])?)?$', '', base)
        return {name, base, base.replace('-', '_'), base.replace('-', '')}
    for bundle, files in bundles.items():
        bid = bundle.rsplit('/', 1)[-1]
        if not any(len(v) >= 4 and v in live_lua_text for v in id_variants(bid)):
            continue
        for rel in files:
            sub = rel[len(bundle) + 1:].split('/')
            variant = sub[0] if len(sub) > 1 else ''
            # tripo bundles are model/tripo/<group>/<id>/<variant>/...
            if bundle.startswith('model/tripo/') and len(sub) > 2:
                if not any(len(v) >= 4 and v in live_lua_text for v in id_variants(sub[0])):
                    continue
                variant = sub[1]
            if not variant or variant in live_lua_text:
                mark(rel, 'composite')

    # Prefix literals such as "Textures/DishIcons/" .. name .. ".png": include files
    # directly in that folder when the file stem occurs in live Lua.
    for lit in literals:
        if lit.endswith('/') and '/' in lit.rstrip('/'):
            prefix = lit.lstrip('/')
            for rel in index:
                if rel.startswith(prefix) and '/' not in rel[len(prefix):]:
                    stem = os.path.splitext(rel[len(prefix):])[0]
                    if len(stem) >= 3 and stem in live_lua_text:
                        mark(rel, 'composite')

    # Transitive references from used text assets.
    queue = [r for r in used if r.lower().endswith(TEXT_ASSETS)]
    while queue:
        rel = queue.pop()
        root = os.path.join(src, index[rel]['root'])
        try:
            content = open(os.path.join(root, rel), encoding='utf-8', errors='replace').read()
        except OSError:
            continue
        here = os.path.dirname(rel)
        for ref in ASSET_REF.findall(content):
            ref = ref.strip().replace('\\', '/')
            for cand in (ref.lstrip('/'), os.path.normpath(os.path.join(here, ref)),
                         os.path.normpath(os.path.join(os.path.dirname(here), ref))):
                hit = cand if cand in index else lower.get(cand.lower())
                if hit and mark(hit, 'linked') and hit.lower().endswith(TEXT_ASSETS):
                    queue.append(hit)

    # ---- Report ------------------------------------------------------------
    by_how = collections.defaultdict(lambda: [0, 0])
    by_ext = collections.defaultdict(lambda: [0, 0])
    for rel, how in used.items():
        size = index[rel]['size']
        by_how[how][0] += 1; by_how[how][1] += size
        ext = os.path.splitext(rel)[1].lower() or '(none)'
        by_ext[ext][0] += 1; by_ext[ext][1] += size
    unused = {r: v for r, v in index.items() if r not in used}
    top_unused = collections.Counter()
    for rel, v in unused.items():
        top_unused['/'.join(rel.split('/')[:3])] += v['size']

    out = {
        'source': os.path.relpath(src, PROJECT),
        'modules': modules,
        'unreachableModules': unreachable,
        'externalRequires': dict(external),
        'assets': {rel: {'how': how, 'size': index[rel]['size']} for rel, how in sorted(used.items())},
        'unreferencedAssets': sorted(unused),
    }
    docs = os.path.join(PROJECT, 'docs', 'port')
    os.makedirs(docs, exist_ok=True)
    json.dump(out, open(os.path.join(docs, 'inventory.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)

    mb = lambda b: f'{b / 1e6:.1f} MB'
    live_lines = sum(m['lines'] for m in modules)
    eng = [m for m in modules if m['engine']]
    mig = [m for m in modules if m['saveMigration']]
    lines = [
        '# 原版拔萝卜：在用代码与资源清单', '',
        f'由 `tools/port/inventory.py` 生成，来源 `{out["source"]}`。资源判定是静态推断，场景移植时逐个核对。', '',
        '## Lua 模块', '',
        f'- 入口 `main.lua` 可达（含动态 require）：{len(modules)} 个文件，{live_lines} 行',
        f'- 其中涉及引擎/界面：{len(eng)} 个，{sum(m["lines"] for m in eng)} 行；纯规则：{len(modules) - len(eng)} 个，'
        f'{live_lines - sum(m["lines"] for m in eng)} 行',
        f'- 旧存档迁移（233 版不搬）：{len(mig)} 个，{sum(m["lines"] for m in mig)} 行',
        f'- 不可达：{len(unreachable)} 个（{", ".join(unreachable) or "无"}）',
        f'- 引擎库依赖：{", ".join(f"`{k}`" for k in sorted(external))}', '',
        '## 资源（已排除 Maker 构建忽略目录）', '',
        '| 判定 | 文件数 | 体积 |', '|---|---:|---:|',
    ]
    for how in ('exact', 'linked', 'composite'):
        c, s = by_how.get(how, [0, 0])
        lines.append(f'| {how} | {c} | {mb(s)} |')
    total_used = sum(v[1] for v in by_how.values())
    lines += [f'| **在用合计** | {len(used)} | {mb(total_used)} |',
              f'| 未引用 | {len(unused)} | {mb(sum(v["size"] for v in unused.values()))} |', '',
              '### 在用资源按类型', '', '| 类型 | 文件数 | 体积 |', '|---|---:|---:|']
    for ext, (c, s) in sorted(by_ext.items(), key=lambda kv: -kv[1][1]):
        lines.append(f'| {ext} | {c} | {mb(s)} |')
    lines += ['', '### 未引用的大目录（前 15）', '', '| 目录 | 体积 |', '|---|---:|']
    for d, s in top_unused.most_common(15):
        lines.append(f'| `{d}` | {mb(s)} |')
    lines += ['', '### 模块清单', '', '| 模块 | 行数 | 涉及引擎 |', '|---|---:|:---:|']
    for m in sorted(modules, key=lambda m: -m['lines']):
        lines.append(f'| `{m["path"]}` | {m["lines"]} | {"是" if m["engine"] else ""} |')
    open(os.path.join(docs, 'inventory.md'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    print(f'modules {len(modules)} ({live_lines} lines), unreachable {len(unreachable)}')
    print(f'assets used {len(used)} ({mb(total_used)}), unreferenced {len(unused)}')
    for how, (c, s) in by_how.items():
        print(f'  {how}: {c} files {mb(s)}')


if __name__ == '__main__':
    main()
