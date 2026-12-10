#!/usr/bin/env python3
"""Cocos 命令行构建偶尔在导入器还没注册完时启动资源库，会把 .meta 改写成 importer "*"。
这个脚本按扩展名把 importer/ver 改回来（保留 uuid 和 userData），返回修复的文件数。"""
import json, pathlib, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / 'assets'
BY_EXT = {
    '.ts': ('typescript', '4.0.24'),
    '.scene': ('scene', '1.1.50'),
    '.mtl': ('material', '1.0.21'),
    '.effect': ('effect', '1.7.1'),
    '.prefab': ('prefab', '1.1.50'),
    '.json': ('json', '2.0.1'),
    '.png': ('image', '1.0.27'),
    '.jpg': ('image', '1.0.27'),
    '.webp': ('image', '1.0.27'),
    '.mp3': ('audio-clip', '1.0.0'),
    '.ogg': ('audio-clip', '1.0.0'),
    '.wav': ('audio-clip', '1.0.0'),
    '.glb': ('gltf', '2.3.14'),
    '.bin': ('buffer', '1.0.0'),
}
fixed = []
for meta in ROOT.rglob('*.meta'):
    data = json.loads(meta.read_text())
    if data.get('importer') != '*':
        continue
    target = meta.with_suffix('')
    if target.is_dir():
        imp = ('directory', '1.2.0')
    else:
        imp = BY_EXT.get(target.suffix.lower())
    if not imp:
        print(f'unknown importer for {target}', file=sys.stderr)
        continue
    data['importer'], data['ver'] = imp
    if imp[0] == 'directory':
        data['files'] = []
    meta.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')
    fixed.append(str(meta.relative_to(ROOT)))
for f in fixed:
    print('fixed', f)
print(len(fixed))
