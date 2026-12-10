#!/usr/bin/env python3
"""用打包后的（已应用 runtime/lua-patches 的）原版脚本重跑原版 tests/*.lua，并与基准对比。

Usage: node tools/pack-lua.mjs && python3 -I tools/port/patched_specs.py
另跑 tools/port/specs/*.lua（233 版自己的规则测试，必须全过）。
基准：docs/port/lua-test-baseline.json（原版未打补丁时的结果，由 lua_baseline.py 生成）。
原版目录只读：脚本解到 .cache/patched-src/scripts，tests/ 与 assets/ 用软链。
"""
import json, os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.abspath(os.path.join(HERE, '..', '..'))
ORIGIN = os.path.abspath(os.path.join(PROJECT, '..', 'TapTap', '原版'))
LUA = os.path.join(PROJECT, '.cache', 'bin', 'lua5.4')
PACK = os.path.join(PROJECT, '.cache', 'gamedata', 'lua-pack.json')
OUT = os.path.join(PROJECT, '.cache', 'patched-src')

# 233 版有意改变的原版规则：结果必须与这里写的一致（状态 + 首个出错位置），否则仍算 WORSE。
EXPECTED = {
    'classic_rewards_spec.lua': ('failing', 'tests/classic_rewards_spec.lua:46:',
        '原版断言“Lua 侧 180 秒广告超时后，迟到的成功回调不发奖”；233 版去掉 Lua 超时、以宿主 Ads.ts 结果为准'
        '（无回调 120 秒判失败、播放中上限 10 分钟），所以 181 秒后到的完整观看照常发奖'),
}
# 状态与基准相同、但首个出错位置变了的（仅说明）：
NOTES = {
    'inventory_ads_spec.lua': ('tests/inventory_ads_spec.lua:51:', '同上，181 秒后到的完整观看照常扩容（原版基准在第 94 行失败）'),
}
# monitoring.lua：233 版上报端换成百度统计（enabled 仍为 true），结果与原版基准完全相同（含首个出错位置）。


def main():
    pack = json.load(open(PACK, encoding='utf-8'))
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    # 原版 scripts/ 全量（含 Tests/ 等未打包的），再用打包结果覆盖
    shutil.copytree(os.path.join(ORIGIN, 'scripts'), os.path.join(OUT, 'scripts'))
    for key, src in pack.items():
        if key.startswith('scripts/'):
            path = os.path.join(OUT, key)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            open(path, 'w', encoding='utf-8').write(src)
    for name in ('tests', 'assets'):
        os.symlink(os.path.join(ORIGIN, name), os.path.join(OUT, name))
    base = {r['test']: r['status'] for r in json.load(open(os.path.join(PROJECT, 'docs/port/lua-test-baseline.json')))['results']}
    worse = 0
    for name in sorted(base):
        proc = subprocess.run([LUA, f'tests/{name}'], cwd=OUT, capture_output=True, text=True, timeout=300)
        status = 'pass' if proc.returncode == 0 else 'failing'
        err = '' if status == 'pass' else (proc.stderr.strip().splitlines() or [''])[0][:200]
        mark = 'same' if status == base[name] else ('BETTER' if status == 'pass' else 'WORSE')
        note = ''
        if name in EXPECTED:
            want, where, why = EXPECTED[name]
            if status == want and where in err:
                mark, note = 'EXPECT', why
            else:
                mark, note = 'WORSE', '与预期的 233 改动不符：' + why
        elif name in NOTES and NOTES[name][0] in err:
            note = NOTES[name][1]
        if mark == 'WORSE':
            worse += 1
        err = err.replace(LUA + ': ', '')
        print(f'{status:8s} {mark:6s} {name} {err}' + (f'\n         └ {note}' if note else ''))
    # 233 版自己的规则测试（tools/port/specs/*.lua，必须全过）
    specs = os.path.join(HERE, 'specs')
    for name in sorted(n for n in os.listdir(specs) if n.endswith('.lua')):
        shutil.copy(os.path.join(specs, name), os.path.join(OUT, name))
        proc = subprocess.run([LUA, name], cwd=OUT, capture_output=True, text=True, timeout=300)
        ok = proc.returncode == 0
        if not ok:
            worse += 1
        tail = (proc.stdout.strip().splitlines() or [''])[-1] if ok else (proc.stderr.strip().splitlines() or [''])[0].replace(LUA + ': ', '')
        print(f'{"pass" if ok else "failing":8s} {"233" if ok else "WORSE":6s} {name} {tail}')
    sys.exit(1 if worse else 0)


if __name__ == '__main__':
    main()
