#!/usr/bin/env python3
"""Translate UrhoX BLGL surface shaders (Godot-style `shader_type spatial`) into
Cocos Creator 3.8 surface-shader effects, and write runtime/shaders/mapping.json.

Output (relative to the radish-pulling-simulator-233 project root):
  assets/resources/effects/blgl-lit.effect    every shading_model_pbr shader, one technique each
  assets/resources/effects/blgl-unlit.effect  every shading_model_unlit shader, one technique each
  runtime/shaders/mapping.json                BLGL path / Urho technique path -> effect, technique, props

Every technique shares one program per effect and selects its code with the
embedded macro BLGL_ID (no per-shader program duplication in the build). BLGL
uniforms keep their names as Cocos properties; storage is packed into a generic
UBO (blgl_p0..N) via property `target`s. Samplers keep their names and are bound to
generic slots blgl_tex0..N. The shader body runs in Urho space: inputs are
mirrored on Z (x, y, -z) before the body and outputs mirrored back afterwards,
so object/world-space logic reproduces the Urho result exactly.

Usage:
  python3 runtime/shaders/blgl2cocos.py              # shaders in use (docs/port/inventory.json)
  python3 runtime/shaders/blgl2cocos.py --all        # every .shader under Shaders/BLGL
  python3 runtime/shaders/blgl2cocos.py --check      # parse + translate, write nothing
Existing .meta files keep their uuid; new ones get a fresh uuid4.
"""
import argparse
import json
import textwrap
import os
import re
import sys
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.normpath(os.path.join(HERE, '..', '..'))
DEFAULT_SOURCE = os.path.normpath(os.path.join(PROJECT, '..', 'TapTap', '原版'))
COCOS_CHUNKS = ('/Applications/Cocos/Creator/3.8.8/CocosCreator.app/Contents/Resources/'
                'resources/3d/engine/editor/assets/chunks')
EFFECT_DIR = os.path.join(PROJECT, 'assets', 'resources', 'effects')
MAPPING = os.path.join(HERE, 'mapping.json')

# ---------------------------------------------------------------------------
# GLSL vocabulary

GLSL_RESERVED = set('''
attribute const uniform varying buffer shared coherent volatile restrict readonly writeonly
atomic_uint layout centroid flat smooth noperspective patch sample break continue do for
while switch case default if else subroutine in out inout float double int void bool true
false invariant precise discard return mat2 mat3 mat4 dmat2 dmat3 dmat4 mat2x2 mat2x3 mat2x4
mat3x2 mat3x3 mat3x4 mat4x2 mat4x3 mat4x4 vec2 vec3 vec4 ivec2 ivec3 ivec4 bvec2 bvec3 bvec4
dvec2 dvec3 dvec4 uint uvec2 uvec3 uvec4 lowp mediump highp precision sampler1D sampler2D
sampler3D samplerCube sampler2DShadow samplerCubeShadow sampler2DArray isampler2D usampler2D
struct common partition active asm class union enum typedef template this resource goto
inline noinline public static extern external interface long short half fixed unsigned
superp input output hvec2 hvec3 hvec4 fvec2 fvec3 fvec4 sampler3DRect filter image1D image2D
image3D imageCube iimage2D uimage2D sizeof cast namespace using row_major packed
'''.split())

# Built-in functions/types we must never rename.
GLSL_FUNCS = set('''
radians degrees sin cos tan asin acos atan pow exp log exp2 log2 sqrt inversesqrt abs sign
floor ceil fract mod min max clamp mix step smoothstep length distance dot cross normalize
faceforward reflect refract matrixCompMult lessThan lessThanEqual greaterThan greaterThanEqual
equal notEqual any all not texture
'''.split()) | {'float', 'int', 'bool', 'vec2', 'vec3', 'vec4', 'mat2', 'mat3', 'mat4',
                'ivec2', 'ivec3', 'ivec4', 'bvec2', 'bvec3', 'bvec4', 'void', 'return',
                'if', 'else', 'for', 'while', 'do', 'break', 'continue', 'discard', 'true',
                'false', 'const', 'in', 'out', 'inout', 'highp', 'mediump', 'lowp'}

# Not available in GLSL ES 1.00 (WebGL1) or not supported by the translator.
FORBIDDEN_CALLS = re.compile(r'\b(textureLod|texelFetch|textureSize|textureProj|textureGrad|'
                             r'textureOffset|round|roundEven|trunc|isnan|isinf|sinh|cosh|tanh|'
                             r'asinh|acosh|atanh|inverse|transpose|determinant|fwidth|dFdx|dFdy|'
                             r'modf|outerProduct|floatBitsToInt|intBitsToFloat|packUnorm2x16|uint)\b')

BUILTINS_VERTEX = {'VERTEX': 'vec3', 'NORMAL': 'vec3', 'TANGENT': 'vec3', 'BINORMAL': 'vec3',
                   'UV': 'vec2', 'COLOR': 'vec4'}
BUILTINS_FRAGMENT_IN = {'VERTEX': 'vec3', 'NORMAL': 'vec3', 'UV': 'vec2', 'COLOR': 'vec4'}
FRAGMENT_OUT = {  # name: (type, Godot/UrhoX default)
    'ALBEDO': ('vec3', 'vec3(1.0)'),
    'ALPHA': ('float', '1.0'),
    'ROUGHNESS': ('float', '1.0'),
    'METALLIC': ('float', '0.0'),
    'SPECULAR': ('float', '0.5'),
    'AO': ('float', '1.0'),
    'EMISSION': ('vec3', 'vec3(0.0)'),
    'NORMAL_MAP': ('vec3', 'vec3(0.5, 0.5, 1.0)'),
    'ALPHA_SCISSOR_THRESHOLD': ('float', '0.0'),
}
FRAGMENT_PARAMS = (['inout vec3 blgl_VERTEX', 'inout vec3 blgl_NORMAL', 'inout vec2 blgl_UV', 'inout vec4 blgl_COLOR'] +
                   ['inout %s blgl_%s' % (typ, n) for n, (typ, _) in FRAGMENT_OUT.items()])
GLOBAL_BUILTINS = {'TIME': 'cc_time.x', 'CAMERA_POSITION_WORLD': 'blgl_mirror(cc_cameraPos.xyz)'}

RENDER_MODES = {
    'shading_model_pbr', 'shading_model_unlit', 'unshaded',
    'blend_mix', 'blend_add', 'blend_premul_alpha',
    'cull_back', 'cull_front', 'cull_disabled',
    'depth_draw_never', 'depth_draw_opaque', 'depth_draw_always', 'depth_test_disabled',
}
TYPE_SIZE = {'float': 1, 'vec2': 2, 'vec3': 3, 'vec4': 4}

# Hand fixes, applied to the BLGL source text before parsing:
#   'Shaders/BLGL/X.shader': [(regex, replacement, 'why'), ...]
# Every regex must match at least once, so a stale fix fails loudly after a re-sync.
# None are needed today. Known UrhoX quirk NOT reproduced on purpose: UrhoX turns a
# negative literal in a ternary branch positive (Hidden/*.shader polar_angle); the
# result there is only used through 2*pi-periodic sin(), so the output is identical.
HAND_FIXES = {}


class BlglError(Exception):
    pass


# ---------------------------------------------------------------------------
# Parsing

def strip_comments(src):
    src = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), src, flags=re.S)
    return re.sub(r'//[^\n]*', '', src)


def split_toplevel(src):
    items, depth, start, i = [], 0, 0, 0
    brace = None
    while i < len(src):
        c = src[i]
        if c == '{':
            if depth == 0:
                brace = i
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                items.append(('func', src[start:brace].strip(), src[brace + 1:i]))
                start = i + 1
        elif c == ';' and depth == 0:
            items.append(('stmt', src[start:i].strip()))
            start = i + 1
        i += 1
    if src[start:].strip():
        raise BlglError('trailing text: %r' % src[start:].strip()[:60])
    return items


def split_args(s):
    out, depth, cur = [], 0, ''
    for c in s:
        if c in '([':
            depth += 1
        elif c in ')]':
            depth -= 1
        if c == ',' and depth == 0:
            out.append(cur.strip())
            cur = ''
        else:
            cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


def eval_num(expr):
    e = expr.strip().rstrip('fF')
    if not re.fullmatch(r'[\d\.\s\+\-\*/\(\)eE]+', e):
        raise BlglError('unsupported default value %r' % expr)
    return float(eval(e, {'__builtins__': {}}, {}))  # noqa: S307 - digits/operators only


def parse_default(typ, expr):
    n = TYPE_SIZE[typ]
    if expr is None:
        vals = [0.0] * n
    else:
        m = re.fullmatch(r'\s*(vec[234]|float)\s*\((.*)\)\s*', expr, re.S)
        vals = [eval_num(a) for a in split_args(m.group(2))] if m else [eval_num(expr)]
        if len(vals) == 1 and n > 1:
            vals = vals * n
        if len(vals) != n:
            raise BlglError('default %r does not match %s' % (expr, typ))
    vals = [round(v, 9) for v in vals]
    return vals[0] if n == 1 else vals


class Shader:
    def __init__(self, path, rel):
        self.path, self.rel = path, rel                  # rel: "Shaders/BLGL/X.shader"
        self.stem = rel[len('Shaders/BLGL/'):-len('.shader')]
        self.tech_name = self.stem.replace('/', '_')
        self.render_mode = []
        self.uniforms = []      # dict(name, type, hints, default)
        self.samplers = []      # dict(name, hints)
        self.varyings = []      # dict(name, type)
        self.consts = []        # dict(name, type, expr)
        self.funcs = []         # dict(name, ret, params, body)
        self.notes = []
        self.parse()

    def parse(self):
        src = open(self.path, encoding='utf-8').read()
        for pattern, repl, why in HAND_FIXES.get(self.rel, []):
            src, n = re.subn(pattern, repl, src)
            if not n:
                raise BlglError('hand fix no longer matches (%s): %s' % (why, pattern))
            self.notes.append('hand fix: ' + why)
        src = strip_comments(src)
        for item in split_toplevel(src):
            if item[0] == 'func':
                head, body = item[1], item[2]
                m = re.fullmatch(r'(\w+)\s+(\w+)\s*\((.*)\)', head, re.S)
                if not m:
                    raise BlglError('cannot parse function header %r' % head)
                self.funcs.append({'ret': m.group(1), 'name': m.group(2),
                                   'params': ' '.join(m.group(3).split()), 'body': body})
                continue
            st = ' '.join(item[1].split())
            if not st:
                continue
            if st.startswith('shader_type'):
                if st.split()[1] != 'spatial':
                    raise BlglError('only shader_type spatial is supported')
            elif st.startswith('render_mode'):
                self.render_mode += [x.strip() for x in st[len('render_mode'):].split(',') if x.strip()]
            elif st.startswith('uniform '):
                self.parse_uniform(st)
            elif st.startswith('varying '):
                m = re.fullmatch(r'varying\s+(?:(?:highp|mediump|lowp)\s+)?(float|vec2|vec3|vec4)\s+(\w+)', st)
                if not m:
                    raise BlglError('unsupported varying %r' % st)
                self.varyings.append({'type': m.group(1), 'name': m.group(2)})
            elif st.startswith('const '):
                m = re.fullmatch(r'const\s+(\w+)\s+(\w+)\s*=\s*(.*)', st)
                if not m:
                    raise BlglError('unsupported const %r' % st)
                self.consts.append({'type': m.group(1), 'name': m.group(2), 'expr': m.group(3)})
            else:
                raise BlglError('unsupported top-level statement %r' % st)
        for rm in self.render_mode:
            if rm not in RENDER_MODES:
                raise BlglError('unsupported render_mode %s' % rm)
        names = [f['name'] for f in self.funcs]
        if len(set(names)) != len(names):
            raise BlglError('function overloading is not supported')

    def parse_uniform(self, st):
        m = re.fullmatch(r'uniform\s+(?:(?:highp|mediump|lowp)\s+)?(\w+)\s+(\w+)\s*(.*)', st)
        if not m:
            raise BlglError('cannot parse uniform %r' % st)
        typ, name, rest = m.group(1), m.group(2), m.group(3).strip()
        hints, default = [], None
        if rest.startswith(':'):
            rest = rest[1:]
            depth, cut = 0, len(rest)
            for i, c in enumerate(rest):
                depth += c == '('
                depth -= c == ')'
                if c == '=' and depth == 0:
                    cut = i
                    break
            hints = split_args(rest[:cut])
            rest = rest[cut:].strip()
        if rest.startswith('='):
            default = rest[1:].strip()
        elif rest:
            raise BlglError('cannot parse uniform %r' % st)
        if typ == 'sampler2D':
            self.samplers.append({'name': name, 'hints': hints})
        elif typ in TYPE_SIZE:
            self.uniforms.append({'name': name, 'type': typ, 'hints': hints,
                                  'default': parse_default(typ, default)})
        else:
            raise BlglError('unsupported uniform type %s %s' % (typ, name))

    # ---- render state ------------------------------------------------------
    @property
    def unlit(self):
        return 'shading_model_unlit' in self.render_mode or 'unshaded' in self.render_mode

    @property
    def blend(self):
        for b in ('blend_mix', 'blend_add', 'blend_premul_alpha'):
            if b in self.render_mode:
                return b
        return None

    @property
    def cull(self):
        if 'cull_disabled' in self.render_mode:
            return 'none'
        if 'cull_front' in self.render_mode:
            return 'front'
        return 'back'

    @property
    def depth_write(self):
        if 'depth_draw_never' in self.render_mode:
            return False
        if 'depth_draw_always' in self.render_mode:
            return True
        return self.blend is None

    @property
    def depth_test(self):
        return 'depth_test_disabled' not in self.render_mode

    def func(self, name):
        for f in self.funcs:
            if f['name'] == name:
                return f
        return None


# ---------------------------------------------------------------------------
# Analysis helpers

IDENT = re.compile(r'(?<![\w.])([A-Za-z_]\w*)(\s*\()?')


def idents(code):
    return {m.group(1) for m in IDENT.finditer(code)}


def calls(code):
    return {m.group(1) for m in IDENT.finditer(code) if m.group(2)}


def written(code, name):
    """True if `name` (optionally swizzled) is assigned in code."""
    return re.search(r'(?<![\w.])%s(\s*\.\s*[xyzwrgba]+)?\s*([+\-*/]?=)(?!=)' % name, code) is not None


def reachable(shader, root):
    seen, order = set(), []
    helpers = {f['name'] for f in shader.funcs if f['name'] not in ('vertex', 'fragment', 'light')}

    def visit(name):
        f = shader.func(name)
        for c in sorted(calls(f['body'])):
            if c in helpers and c not in seen:
                seen.add(c)
                visit(c)
    if shader.func(root):
        visit(root)
    return [f for f in shader.funcs if f['name'] in seen]  # keep source order


def load_cocos_macros():
    names = set()
    if not os.path.isdir(COCOS_CHUNKS):
        print('warning: Cocos chunk dir not found; macro clash check skipped', file=sys.stderr)
        return names
    pat = re.compile(r'^\s*#\s*(?:pragma\s+)?define\s+([A-Za-z_]\w*)', re.M)
    for root, _, files in os.walk(COCOS_CHUNKS):
        for fn in files:
            if fn.endswith('.chunk'):
                names.update(pat.findall(open(os.path.join(root, fn), encoding='utf-8').read()))
    return names


# ---------------------------------------------------------------------------
# Translation of one shader

class Translated:
    pass


def pack_slots(entries, base_name):
    """entries: list of (prop_name, type). Returns {prop: target_expr}, slot_count."""
    slots = []  # list of lists of free component letters
    target = {}
    order = sorted(range(len(entries)), key=lambda i: (-TYPE_SIZE[entries[i][1]], i))
    for i in order:
        name, typ = entries[i]
        size = TYPE_SIZE[typ]
        placed = None
        if size == 4:
            slots.append([])
            placed = (len(slots) - 1, '')
        elif size == 3:
            slots.append(['w'])
            placed = (len(slots) - 1, '.xyz')
        elif size == 2:
            for si, free in enumerate(slots):
                if free == ['z', 'w']:
                    free.clear()
                    placed = (si, '.zw')
                    break
            if placed is None:
                slots.append(['z', 'w'])
                placed = (len(slots) - 1, '.xy')
        else:
            for si, free in enumerate(slots):
                if free:
                    placed = (si, '.' + free.pop(0))
                    break
            if placed is None:
                slots.append(['y', 'z', 'w'])
                placed = (len(slots) - 1, '.x')
        target[name] = '%s%d%s' % (base_name, placed[0], placed[1])
    return target, len(slots)


def find_call_end(code, open_idx):
    depth = 0
    for i in range(open_idx, len(code)):
        if code[i] == '(':
            depth += 1
        elif code[i] == ')':
            depth -= 1
            if depth == 0:
                return i
    raise BlglError('unbalanced parentheses')


def block(header, body):
    """Format a function: dedented body lines, blank lines (left by comment stripping) dropped."""
    lines = [l.rstrip() for l in textwrap.dedent(body.strip('\n')).split('\n')]
    return [header + ' {'] + ['  ' + l for l in lines if l.strip()] + ['}']


def translate(shader, cocos_macros):
    t = Translated()
    t.shader = shader
    if shader.func('light'):
        raise BlglError('light() is not supported')
    vfunc, ffunc = shader.func('vertex'), shader.func('fragment')
    if not ffunc:
        raise BlglError('fragment() is required')

    # Uniform packing (BLGL uniforms + one sRGB flag per sampler).
    srgb_props = []
    for s in shader.samplers:
        s['srgb_prop'] = s['name'] + '_srgb'
        s['srgb_default'] = 1.0 if 'source_color' in s['hints'] else 0.0
        if 'hint_normal' in s['hints']:
            s['default_tex'] = 'normal'
        elif 'hint_default_black' in s['hints'] or 'hint_black' in s['hints']:
            s['default_tex'] = 'black'
        else:
            s['default_tex'] = 'white'
        srgb_props.append((s['srgb_prop'], 'float'))
    entries = [(u['name'], u['type']) for u in shader.uniforms] + srgb_props
    t.targets, t.slot_count = pack_slots(entries, 'blgl_p')
    for i, s in enumerate(shader.samplers):
        s['slot'] = 'blgl_tex%d' % i

    uniform_names = {u['name'] for u in shader.uniforms}
    sampler_names = {s['name'] for s in shader.samplers}
    varying_names = {v['name'] for v in shader.varyings}
    const_names = {c['name'] for c in shader.consts}
    helper_names = {f['name'] for f in shader.funcs if f['name'] not in ('vertex', 'fragment')}
    globals_ = uniform_names | sampler_names | varying_names | const_names

    # Which varyings reach the fragment stage.
    frag_code = ffunc['body'] + ''.join(f['body'] for f in reachable(shader, 'fragment'))
    vert_code = (vfunc['body'] if vfunc else '') + ''.join(f['body'] for f in reachable(shader, 'vertex'))
    t.frag_varyings = [v for v in shader.varyings if v['name'] in idents(frag_code)]
    t.vs_only_varyings = [v for v in shader.varyings if v['name'] not in idents(frag_code)]
    for v in t.frag_varyings:
        if not vfunc or v['name'] not in idents(vert_code):
            raise BlglError('varying %s is read in fragment() but never written in vertex()' % v['name'])

    sampler_use = {'vs': set(), 'fs': set()}
    all_idents = set()
    for f in shader.funcs:
        all_idents |= idents(f['params'] + ' ' + f['body'])

    def rewrite(code, stage, func_name, local_renames):
        allowed_caps = set(GLOBAL_BUILTINS)
        if func_name == 'vertex':
            allowed_caps |= set(BUILTINS_VERTEX)
        elif func_name == 'fragment':
            allowed_caps |= set(BUILTINS_FRAGMENT_IN) | set(FRAGMENT_OUT)
        bad = FORBIDDEN_CALLS.search(code)
        if bad:
            raise BlglError('%s(): %s is not supported (WebGL1/translator)' % (func_name, bad.group(1)))

        # texture(sampler, uv) -> blgl_s_<sampler>(uv)
        out, pos = '', 0
        for m in re.finditer(r'(?<![\w.])texture\s*\(\s*([A-Za-z_]\w*)\s*,', code):
            name = m.group(1)
            if name not in sampler_names:
                raise BlglError('%s(): texture() on unknown sampler %s' % (func_name, name))
            end = find_call_end(code, code.index('(', m.start()))
            if len(split_args(code[m.end():end])) != 1:
                raise BlglError('%s(): texture() with a bias argument is not supported' % func_name)
            sampler_use[stage].add(name)
            out += code[pos:m.start()] + 'blgl_s_%s(' % name
            pos = m.end()
        code = out + code[pos:]

        def repl(m):
            name, paren = m.group(1), m.group(2) or ''
            if name.startswith('blgl_s_'):
                return m.group(0)
            if name in local_renames:
                return local_renames[name] + paren
            if paren and name in helper_names:
                return 'blgl_f_%s%s' % (name, paren)
            if name in sampler_names:
                raise BlglError('%s(): sampler %s used outside texture()' % (func_name, name))
            if name in uniform_names:
                return t.targets[name] + paren
            if name in varying_names:
                v = next(v for v in shader.varyings if v['name'] == name)
                if stage == 'vs' and v in t.vs_only_varyings:
                    return 'blgl_vs_%s%s' % (name, paren)
                return 'v_blgl_%s%s' % (name, paren)
            if name in const_names:
                return 'blgl_c_%s%s' % (name, paren)
            if name in GLOBAL_BUILTINS:
                return GLOBAL_BUILTINS[name] + paren
            if re.fullmatch(r'[A-Z][A-Z0-9_]*', name):
                if name not in allowed_caps:
                    raise BlglError('%s(): built-in %s is not supported here' % (func_name, name))
                return 'blgl_%s%s' % (name, paren)
            if name in GLSL_FUNCS:
                return m.group(0)
            if name in GLSL_RESERVED or name in cocos_macros or name.startswith('gl_') or '__' in name \
                    or name.startswith('cc_') or name.startswith('blgl_') or name.startswith('v_blgl'):
                if name + '_x' in all_idents:
                    raise BlglError('cannot rename %s: %s_x already exists' % (name, name))
                return name + '_x' + paren
            return m.group(0)
        return IDENT.sub(repl, code)

    def local_renames_for(f):
        """Locals/params that shadow a global uniform/varying/const get renamed in this function."""
        decl = re.compile(r'(?<![\w.])(?:float|int|bool|vec[234]|ivec[234]|mat[234])\s+([A-Za-z_]\w*)')
        text = f['params'] + ' ; ' + f['body']
        ren = {}
        for m in decl.finditer(text):
            name = m.group(1)
            if name in globals_ or name in helper_names:
                first_use = re.search(r'(?<![\w.])%s\b' % name, text)
                if first_use and first_use.start() < m.start(1):
                    raise BlglError('%s(): %s is used before a local of the same name shadows it' %
                                    (f['name'], name))
                ren[name] = 'l_' + name
        return ren

    def emit_helpers(stage, root):
        code = []
        for f in reachable(shader, root):
            ren = local_renames_for(f)
            params = rewrite(f['params'], stage, f['name'], ren)
            body = rewrite(f['body'], stage, f['name'], ren)
            code += block('%s blgl_f_%s(%s)' % (f['ret'], f['name'], params), body)
        return code

    # ---- vertex stage ----------------------------------------------------------
    t.vs_code = []
    t.has_vertex = vfunc is not None
    t.vertex_uses = set()
    if vfunc:
        t.vertex_uses = idents(vfunc['body']) & set(BUILTINS_VERTEX)
        for name in ('BINORMAL',):
            if written(vfunc['body'], name):
                raise BlglError('vertex(): writing BINORMAL is not supported (Cocos rebuilds it)')
        helpers = emit_helpers('vs', 'vertex')
        body = rewrite(vfunc['body'], 'vs', 'vertex', local_renames_for(vfunc))
        t.vs_code += helpers
        t.vs_code += block('void blgl_vertex(inout vec3 blgl_VERTEX, inout vec3 blgl_NORMAL, '
                           'inout vec3 blgl_TANGENT, in vec3 blgl_BINORMAL, inout vec2 blgl_UV, '
                           'inout vec4 blgl_COLOR)', body)
    t.vs_samplers = sorted(sampler_use['vs'])

    # ---- fragment stage --------------------------------------------------------
    fbody = ffunc['body']
    t.frag_writes = {n for n in FRAGMENT_OUT if written(fbody, n)}
    t.frag_uses = idents(fbody) & (set(BUILTINS_FRAGMENT_IN) | set(GLOBAL_BUILTINS))
    helpers = emit_helpers('fs', 'fragment')
    body = rewrite(fbody, 'fs', 'fragment', local_renames_for(ffunc))
    t.fs_code = helpers + block('void blgl_fragment(%s)' % ', '.join(FRAGMENT_PARAMS), body)
    t.fs_samplers = sorted(sampler_use['fs'])
    t.consts_code = {}
    for stage in ('vs', 'fs'):
        t.consts_code[stage] = ['const %s blgl_c_%s = %s;' % (c['type'], c['name'], rewrite(c['expr'], stage, 'const', {}))
                                for c in shader.consts]

    all_code = vert_code + frag_code
    t.uses_time = 'TIME' in idents(all_code)
    t.uses_camera = 'CAMERA_POSITION_WORLD' in idents(all_code)
    t.uses_tangent = bool(t.vertex_uses & {'TANGENT', 'BINORMAL'}) or 'NORMAL_MAP' in t.frag_writes
    t.uses_color = 'COLOR' in t.vertex_uses or 'COLOR' in t.frag_uses or 'COLOR' in idents(frag_code)
    t.alpha_scissor = 'ALPHA_SCISSOR_THRESHOLD' in t.frag_writes
    if shader.unlit:
        ignored = t.frag_writes - {'ALBEDO', 'ALPHA', 'ALPHA_SCISSOR_THRESHOLD', 'EMISSION'}
        if ignored:
            shader.notes.append('unlit: writes to %s are ignored (as in UrhoX unlit)' % ', '.join(sorted(ignored)))
    return t


# ---------------------------------------------------------------------------
# Effect emission

def yaml_num(v):
    if isinstance(v, list):
        return '[%s]' % ', '.join(yaml_num(x) for x in v)
    s = repr(float(v))
    return s[:-2] if s.endswith('.0') else s


def blend_targets(kind):
    if kind == 'blend_mix':
        return ('{ blend: true, blendSrc: src_alpha, blendDst: one_minus_src_alpha, '
                'blendSrcAlpha: src_alpha, blendDstAlpha: one_minus_src_alpha }')
    if kind == 'blend_add':
        return '{ blend: true, blendSrc: src_alpha, blendDst: one, blendSrcAlpha: src_alpha, blendDstAlpha: one }'
    if kind == 'blend_premul_alpha':
        return '{ blend: true, blendSrc: one, blendDst: one_minus_src_alpha, blendSrcAlpha: one, blendDstAlpha: one_minus_src_alpha }'
    raise BlglError(kind)


def technique_yaml(t, bid, prefix):
    s = t.shader
    lines = ['  - name: %s  # %s' % (s.tech_name, s.rel), '    passes:']
    props = []
    for u in s.uniforms:
        props.append('%s: { value: %s, target: %s }' % (u['name'], yaml_num(u['default']), t.targets[u['name']]))
    for sm in s.samplers:
        props.append('%s: { value: %s, target: %s }' % (sm['name'], sm['default_tex'], sm['slot']))
        props.append('%s: { value: %s, target: %s }' % (sm['srgb_prop'], yaml_num(sm['srgb_default']),
                                                        t.targets[sm['srgb_prop']]))
    raster = '{ cullMode: %s }' % s.cull
    depth = '{ depthTest: %s, depthWrite: %s }' % (str(s.depth_test).lower(), str(s.depth_write).lower())
    base = ['    - vert: %s-vs' % prefix, '      frag: %s-fs' % prefix]
    macros = ['BLGL_ID: %d' % bid]
    if s.blend:
        macros.append('CC_FORCE_FORWARD_SHADING: true')
    base.append('      embeddedMacros: { %s }' % ', '.join(macros))
    base.append('      rasterizerState: %s' % raster)
    base.append('      depthStencilState: %s' % depth)
    if s.blend:
        base.append('      blendState: { targets: [ %s ] }' % blend_targets(s.blend))
    if props:
        base.append('      properties:')
        base += ['        ' + p for p in props]
    else:
        base.append('      properties: {}')
    lines += base
    passes = ['default']
    if not s.unlit:
        lines += ['    - vert: %s-vs' % prefix, '      frag: %s-fs' % prefix, '      phase: forward-add',
                  '      propertyIndex: 0',
                  '      embeddedMacros: { BLGL_ID: %d, CC_FORWARD_ADD: true%s }' %
                  (bid, ', CC_FORCE_FORWARD_SHADING: true' if s.blend else ''),
                  '      rasterizerState: %s' % raster]
        if s.blend:
            lines += ['      depthStencilState: { depthFunc: less_equal, depthTest: %s, depthWrite: false }' % str(s.depth_test).lower(),
                      '      blendState: { targets: [ { blend: true, blendSrc: src_alpha, blendDst: one, '
                      'blendSrcAlpha: zero, blendDstAlpha: one } ] }']
        else:
            lines += ['      depthStencilState: { depthFunc: equal, depthTest: true, depthWrite: false }',
                      '      blendState: { targets: [ { blend: true, blendSrc: one, blendDst: one, '
                      'blendSrcAlpha: zero, blendDstAlpha: one } ] }']
        passes.append('forward-add')
    if not s.blend:
        lines += ['    - vert: %s-shadow-vs' % prefix, '      frag: %s-shadow-fs' % prefix,
                  '      phase: shadow-caster', '      propertyIndex: 0',
                  '      embeddedMacros: { BLGL_ID: %d }' % bid,
                  '      rasterizerState: { cullMode: %s }' % ('none' if s.cull == 'none' else 'front')]
        passes.append('shadow-caster')
    t.passes = passes
    return lines


def id_condition(ids):
    return ' || '.join('BLGL_ID == %d' % i for i in ids) if ids else '0'


def indent(lines, n):
    pad = ' ' * n
    return [pad + l if l else l for l in lines]


def build_effect(kind, items):
    """kind: 'lit' | 'unlit'; items: list of Translated in technique order."""
    prefix = 'blgl-%s' % kind
    ids = {id(t): i + 1 for i, t in enumerate(items)}
    nslots = max([t.slot_count for t in items] + [1])
    nfs_tex = max([len(t.shader.samplers) for t in items] + [0])
    nvs_tex = 0
    for t in items:
        for n in t.vs_samplers:
            idx = int(next(s['slot'] for s in t.shader.samplers if s['name'] == n)[len('blgl_tex'):])
            nvs_tex = max(nvs_tex, idx + 1)

    out = ['// GENERATED by runtime/shaders/blgl2cocos.py from radish-pulling-simulator/assets/Shaders/BLGL.',
           '// Do not edit by hand: change the generator (or the BLGL source) and re-run it.',
           '// Technique N (0-based) == BLGL_ID N+1. See runtime/shaders/mapping.json and',
           '// docs/port/workstreams/shaders.md.', '', 'CCEffect %{', '  techniques:']
    for t in items:
        out += technique_yaml(t, ids[id(t)], prefix)
    out += ['}%', '']

    # macros
    def ids_where(pred):
        return [ids[id(t)] for t in items if pred(t)]
    macro = ['#pragma define-meta BLGL_ID range([0, %d])' % len(items)]
    for name, pred in (('CC_SURFACES_USE_TANGENT_SPACE', lambda t: t.uses_tangent),
                       ('CC_SURFACES_USE_VERTEX_COLOR', lambda t: t.uses_color),
                       ('BLGL_HAS_VERTEX', lambda t: t.has_vertex),
                       ('BLGL_NORMAL_MAP', lambda t: 'NORMAL_MAP' in t.frag_writes),
                       ('BLGL_ALPHA_SCISSOR', lambda t: t.alpha_scissor),
                       ('BLGL_TRANSPARENT', lambda t: t.shader.blend is not None)):
        sel = ids_where(pred)
        if sel:
            macro += ['#if %s' % id_condition(sel), '  #define %s 1' % name, '#endif']
        if name.startswith('BLGL_'):  # GLSL #if needs every identifier defined
            macro += ['#ifndef %s' % name, '  #define %s 0' % name, '#endif']
    out += ['CCProgram %s-macros %%{' % prefix] + indent(macro, 2) + ['}%', '']

    ubo = ['uniform BlglParams {'] + ['  vec4 blgl_p%d;' % i for i in range(nslots)] + ['};']
    out += ['CCProgram %s-ubos %%{' % prefix] + indent(ubo, 2) + ['}%', '']

    common = ['// Urho <-> Cocos space: the Cocos scene is the Urho scene mirrored on Z.',
              'vec3 blgl_mirror(vec3 v) { return vec3(v.x, v.y, -v.z); }']
    out += ['CCProgram %s-common %%{' % prefix] + indent(common, 2) + ['}%', '']

    # vertex chunk
    vs = []
    for i in range(nvs_tex):
        vs.append('uniform sampler2D blgl_tex%d;' % i)
    first = True
    for t in items:
        sec = []
        for v in t.frag_varyings:
            sec.append('out %s v_blgl_%s;' % (v['type'], v['name']))
        for v in t.vs_only_varyings:
            sec.append('%s blgl_vs_%s;' % (v['type'], v['name']))
        sec += t.consts_code['vs']
        for sm in t.shader.samplers:
            if sm['name'] in t.vs_samplers:
                sec += sampler_wrapper(sm, t)
        sec += t.vs_code
        if not sec:
            continue
        vs.append('%s BLGL_ID == %d  // %s' % ('#if' if first else '#elif', ids[id(t)], t.shader.stem))
        vs += indent(sec, 2)
        first = False
    if not first:
        vs.append('#endif')
    vs += VERTEX_HOOK.strip('\n').split('\n')
    out += ['CCProgram %s-vertex %%{' % prefix] + indent(vs, 2) + ['}%', '']

    # fragment chunk
    fs = []
    for i in range(nfs_tex):
        fs.append('uniform sampler2D blgl_tex%d;' % i)
    if kind == 'lit':
        fs.append('#include <surfaces/data-structures/standard>')
    first = True
    for t in items:
        sec = ['in %s v_blgl_%s;' % (v['type'], v['name']) for v in t.frag_varyings]
        sec += t.consts_code['fs']
        for sm in t.shader.samplers:
            if sm['name'] in t.fs_samplers:
                sec += sampler_wrapper(sm, t)
        sec += t.fs_code
        fs.append('%s BLGL_ID == %d  // %s' % ('#if' if first else '#elif', ids[id(t)], t.shader.stem))
        fs += indent(sec, 2)
        first = False
    fs += ['#else  // BLGL_ID 0: no technique selected (the editor validates this variant)',
           '  void blgl_fragment(%s) {}' % ', '.join(FRAGMENT_PARAMS), '#endif']
    fs += (FRAGMENT_HOOK_LIT if kind == 'lit' else FRAGMENT_HOOK_UNLIT).strip('\n').split('\n')
    out += ['CCProgram %s-fragment %%{' % prefix] + indent(fs, 2) + ['}%', '']

    if kind == 'lit':
        fs_tail = ['#include <lighting-models/includes/standard>', '#include <surfaces/includes/standard-fs>']
    else:
        fs_tail = ['#include <lighting-models/includes/unlit>', '#include <surfaces/includes/unlit-fs>']
    out += ['CCProgram %s-vs %%{' % prefix, '  precision highp float;',
            '  #include <%s-macros>' % prefix,
            '  #include <surfaces/effect-macros/common-macros>',
            '  #include <surfaces/includes/common-vs>',
            '  #include <%s-ubos>' % prefix, '  #include <%s-common>' % prefix,
            '  #include <%s-vertex>' % prefix,
            '  #include <surfaces/includes/standard-vs>',
            '  #include <shading-entries/main-functions/render-to-scene/vs>', '}%', '']
    out += ['CCProgram %s-fs %%{' % prefix, '  precision highp float;',
            '  #include <%s-macros>' % prefix,
            '  #include <surfaces/effect-macros/common-macros>',
            '  #include <surfaces/includes/common-fs>',
            '  #include <%s-ubos>' % prefix, '  #include <%s-common>' % prefix,
            '  #include <%s-fragment>' % prefix] + ['  ' + l for l in fs_tail] + [
            '  #include <shading-entries/main-functions/render-to-scene/fs>', '}%', '']
    out += ['CCProgram %s-shadow-vs %%{' % prefix, '  precision highp float;',
            '  #include <%s-macros>' % prefix,
            '  #include <surfaces/effect-macros/render-to-shadowmap>',
            '  #include <surfaces/includes/common-vs>',
            '  #include <%s-ubos>' % prefix, '  #include <%s-common>' % prefix,
            '  #include <%s-vertex>' % prefix,
            '  #include <shading-entries/main-functions/render-to-shadowmap/vs>', '}%', '']
    out += ['CCProgram %s-shadow-fs %%{' % prefix, '  precision highp float;',
            '  #include <%s-macros>' % prefix,
            '  #include <surfaces/effect-macros/render-to-shadowmap>',
            '  #include <surfaces/includes/common-fs>',
            '  #include <shading-entries/main-functions/render-to-shadowmap/fs>', '}%', '']
    return '\n'.join(out)


def sampler_wrapper(sm, t):
    return ['vec4 blgl_s_%s(vec2 uv) {' % sm['name'],
            '  vec4 c = texture(%s, uv);' % sm['slot'],
            '  c.rgb = mix(c.rgb, c.rgb * c.rgb, %s);  // %s: SRGBToLinear when the texture is sRGB' %
            (t.targets[sm['srgb_prop']], sm['srgb_prop']),
            '  return c;', '}']


VERTEX_HOOK = r'''
// Runs in every pass (scene, forward-add, shadow-caster) before the world transform.
#define CC_SURFACES_VERTEX_MODIFY_LOCAL_SHARED_DATA
void SurfacesVertexModifyLocalSharedData(inout SurfacesStandardVertexIntermediate In)
{
#if CC_SURFACES_USE_TANGENT_SPACE
  // Meshes without tangents read a zero attribute: derive a tangent from +X (Gram-Schmidt).
  if (dot(In.tangent.xyz, In.tangent.xyz) < 1e-8) {
    vec3 axis = abs(In.normal.x) > 0.99 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
    In.tangent = vec4(normalize(axis - In.normal * dot(In.normal, axis)), 1.0);
  }
#endif
#if BLGL_HAS_VERTEX
  // BLGL vertex() runs in Urho object space (z mirrored).
  vec3 blgl_VERTEX = blgl_mirror(In.position.xyz);
  vec3 blgl_NORMAL = blgl_mirror(In.normal);
  #if CC_SURFACES_USE_TANGENT_SPACE
    vec3 blgl_TANGENT = blgl_mirror(In.tangent.xyz);
    vec3 blgl_BINORMAL = cross(blgl_TANGENT, blgl_NORMAL) * In.tangent.w;  // Urho: B = cross(T, N) * w
  #else
    vec3 blgl_TANGENT = vec3(1.0, 0.0, 0.0);
    vec3 blgl_BINORMAL = vec3(0.0, 0.0, 1.0);
  #endif
  vec2 blgl_UV = In.texCoord;
  #if CC_SURFACES_USE_VERTEX_COLOR
    vec4 blgl_COLOR = In.color;
  #else
    vec4 blgl_COLOR = vec4(1.0);
  #endif
  blgl_vertex(blgl_VERTEX, blgl_NORMAL, blgl_TANGENT, blgl_BINORMAL, blgl_UV, blgl_COLOR);
  In.position.xyz = blgl_mirror(blgl_VERTEX);
  In.normal = blgl_mirror(blgl_NORMAL);
  #if CC_SURFACES_USE_TANGENT_SPACE
    In.tangent.xyz = blgl_mirror(blgl_TANGENT);
  #endif
  In.texCoord = blgl_UV;
  #if CC_SURFACES_USE_VERTEX_COLOR
    In.color = blgl_COLOR;
  #endif
#endif
}
'''

FRAGMENT_PRELUDE = r'''
  vec3 blgl_VERTEX = blgl_mirror(FSInput_worldPos);
  vec3 blgl_NORMAL = blgl_mirror(normalize(FSInput_worldNormal));
  vec2 blgl_UV = FSInput_texcoord;
  vec4 blgl_COLOR = FSInput_vertexColor;
  vec3 blgl_ALBEDO = vec3(1.0);
  float blgl_ALPHA = 1.0;
  float blgl_ROUGHNESS = 1.0;
  float blgl_METALLIC = 0.0;
  float blgl_SPECULAR = 0.5;
  float blgl_AO = 1.0;
  vec3 blgl_EMISSION = vec3(0.0);
  vec3 blgl_NORMAL_MAP = vec3(0.5, 0.5, 1.0);
  float blgl_ALPHA_SCISSOR_THRESHOLD = 0.0;
  blgl_fragment(blgl_VERTEX, blgl_NORMAL, blgl_UV, blgl_COLOR, blgl_ALBEDO, blgl_ALPHA, blgl_ROUGHNESS,
                blgl_METALLIC, blgl_SPECULAR, blgl_AO, blgl_EMISSION, blgl_NORMAL_MAP, blgl_ALPHA_SCISSOR_THRESHOLD);
#if BLGL_ALPHA_SCISSOR
  if (blgl_ALPHA < blgl_ALPHA_SCISSOR_THRESHOLD) discard;
#endif
#if !BLGL_TRANSPARENT
  blgl_ALPHA = 1.0;  // UrhoX: ALPHA only has an effect with blend_*
#endif
'''

FRAGMENT_HOOK_LIT = r'''
// All BLGL outputs are produced here (called last by CCSurfacesFragmentGetMaterialData).
#define CC_SURFACES_FRAGMENT_MODIFY_SHARED_DATA
void SurfacesFragmentModifySharedData(inout SurfacesMaterialData surfaceData)
{''' + FRAGMENT_PRELUDE + r'''
  vec3 n = normalize(blgl_NORMAL);
#if BLGL_NORMAL_MAP && CC_SURFACES_USE_TANGENT_SPACE
  // UrhoX NORMAL_MAP: rgb * 2 - 1 through the native Urho TBN (B = cross(T, N) * w), in Urho space.
  vec3 t = blgl_mirror(FSInput_worldTangent);
  if (dot(t, t) > 1e-8) {
    t = normalize(t);
    vec3 b = cross(t, n) * FSInput_mirrorNormal;
    vec3 d = blgl_NORMAL_MAP * 2.0 - 1.0;
    vec3 p = t * d.x + b * d.y + n * d.z;
    if (dot(p, p) > 1e-12) n = normalize(p);
  }
#endif
  surfaceData.baseColor = vec4(blgl_ALBEDO, blgl_ALPHA);
  surfaceData.worldNormal = blgl_mirror(n);
  surfaceData.emissive = blgl_EMISSION;
  surfaceData.ao = blgl_AO;
  surfaceData.roughness = blgl_ROUGHNESS;
  surfaceData.metallic = blgl_METALLIC;
  surfaceData.specularIntensity = blgl_SPECULAR;  // F0 = 0.08 * SPECULAR in both engines
}
'''

FRAGMENT_HOOK_UNLIT = r'''
#define CC_SURFACES_FRAGMENT_MODIFY_BASECOLOR_AND_TRANSPARENCY
vec4 SurfacesFragmentModifyBaseColorAndTransparency()
{''' + FRAGMENT_PRELUDE + r'''
  return vec4(blgl_ALBEDO + blgl_EMISSION, blgl_ALPHA);
}
'''


# ---------------------------------------------------------------------------
# Urho technique mapping (hand-written effects urho-pbr / urho-unlit)

def _u(typ, default, note=None):
    d = {'type': typ, 'default': default}
    if note:
        d['note'] = note
    return d


URHO_PBR_UNIFORMS = {
    'MatDiffColor': _u('vec4', [1, 1, 1, 1]),
    'MatSpecColor': _u('vec4', [0.5, 0.5, 0.5, 1], 'Cocos specularIntensity = mean(rgb) (F0 = 0.08 * value)'),
    'MatEmissiveColor': _u('vec4', [0, 0, 0, 0], 'Urho vec3/Color; rgb used'),
    'MatEnvMapColor': _u('vec4', [1, 1, 1, 1], 'accepted, unused (no env-cube technique in use)'),
    'Metallic': _u('float', 0.0),
    'Roughness': _u('float', 0.5),
    'UOffset': _u('vec4', [1, 0, 0, 0], 'u = dot(uv, UOffset.xy) + UOffset.w'),
    'VOffset': _u('vec4', [0, 1, 0, 0], 'v = dot(uv, VOffset.xy) + VOffset.w'),
    'sDiffMap_srgb': _u('float', 1.0, 'generated: 1 = diffuse texture is sRGB (texture XML), 0 = linear'),
    'sNormalMap_srgb': _u('float', 0.0, 'generated: 1 = normal texture is sRGB, normally 0'),
}
URHO_UNLIT_UNIFORMS = {
    'MatDiffColor': _u('vec4', [0.6, 0.6, 0.6, 1], 'technique default is 0.6 grey'),
    'UOffset': URHO_PBR_UNIFORMS['UOffset'],
    'VOffset': URHO_PBR_UNIFORMS['VOffset'],
    'sDiffMap_srgb': URHO_PBR_UNIFORMS['sDiffMap_srgb'],
}


def urho_techniques():
    def entry(effect, tech, name, defines, uniforms, samplers, passes, notes):
        uni = {k: dict(v, prop=k) for k, v in uniforms.items()}
        return {'effect': effect, 'effectPath': 'effects/' + effect, 'technique': tech, 'techniqueName': name,
                'defines': defines, 'uniforms': uni, 'samplers': samplers, 'passes': passes,
                'castShadowPass': any(p['phase'] == 'shadow-caster' for p in passes), 'notes': notes}
    diff = {'diffuse': {'prop': 'sDiffMap', 'urhoUnit': 'TU_DIFFUSE', 'defaultTexture': 'white',
                        'srgbProp': 'sDiffMap_srgb', 'define': 'URHO_DIFFMAP'}}
    normal = {'normal': {'prop': 'sNormalMap', 'urhoUnit': 'TU_NORMAL', 'defaultTexture': 'normal',
                         'srgbProp': 'sNormalMap_srgb', 'define': 'URHO_NORMALMAP',
                         'note': 'technique default Textures/DefaultNormal.tga == builtin "normal"'}}
    opaque = [{'phase': 'default', 'cull': 'back', 'depthWrite': True, 'blend': 'none'},
              {'phase': 'forward-add', 'blend': 'one/one', 'depthFunc': 'equal'},
              {'phase': 'shadow-caster', 'cull': 'front'}]
    alpha = [{'phase': 'default', 'cull': 'back', 'depthWrite': False, 'blend': 'src_alpha/one_minus_src_alpha'},
             {'phase': 'forward-add', 'blend': 'src_alpha/one', 'depthFunc': 'less_equal'},
             {'phase': 'shadow-caster', 'cull': 'front'}]
    pbr_notes = ['Urho params Metallic/Roughness/MatSpecColor map to Cocos PBR; Urho squares roughness '
                 'internally and Cocos does not reproduce that exactly',
                 'vertex colours are ignored (as in Urho PBR); define URHO_VERTEXCOLOR to multiply them in',
                 'URHO_ALPHAMASK (alpha < 0.5 discard) is available for ALPHAMASK techniques']
    return {
        'Techniques/PBR/PBRNoTexture.xml': entry('urho-pbr', 0, 'opaque', {}, URHO_PBR_UNIFORMS, {}, opaque,
                                                 pbr_notes + ['NOUV: UVs unused']),
        'Techniques/PBR/PBRDiff.xml': entry('urho-pbr', 0, 'opaque', {'URHO_DIFFMAP': True}, URHO_PBR_UNIFORMS,
                                            diff, opaque, pbr_notes),
        'Techniques/PBR/PBRDiffNormal.xml': entry('urho-pbr', 0, 'opaque', {'URHO_DIFFMAP': True, 'URHO_NORMALMAP': True},
                                                  URHO_PBR_UNIFORMS, dict(diff, **normal), opaque,
                                                  pbr_notes + ['needs tangents (w = handedness); fallback +X tangent if absent']),
        'Techniques/PBR/PBRNoTextureAlpha.xml': entry('urho-pbr', 1, 'alpha', {}, URHO_PBR_UNIFORMS, {}, alpha,
                                                      pbr_notes + ['alpha = MatDiffColor.a; depthWrite off; '
                                                                   'the technique keeps a shadow pass like Urho']),
        'Techniques/NoTextureUnlit.xml': entry('urho-unlit', 0, 'opaque', {}, URHO_UNLIT_UNIFORMS, {},
                                               [{'phase': 'default', 'cull': 'back', 'depthWrite': True, 'blend': 'none'}],
                                               ['no shadow pass (Urho NoTextureUnlit has none)']),
        'Techniques/DiffUnlitParticleAdd.xml': entry(
            'urho-unlit', 2, 'add', {'URHO_DIFFMAP': True, 'URHO_VERTEXCOLOR': True}, URHO_UNLIT_UNIFORMS, diff,
            [{'phase': 'default', 'cull': 'none', 'depthWrite': False, 'blend': 'one/one'}],
            ['used on a BillboardSet (KitchenFx glow): the host builds camera-facing quads with uv + '
             'a_color = billboard colour; colour = MatDiffColor * texture * vertex colour, added ONE/ONE',
             'SoftParticleFadeScale is ignored (no soft particles)']),
    }


CONVENTIONS = {
    'space': 'Cocos = Urho mirrored on Z. BLGL code runs in Urho space internally, so pass Urho-space '
             'uniform values unchanged (mesh_frame, hold_support, pump_data, ...).',
    'values': 'Uniform values are used as-is (UrhoX colours are linear; no linear:true conversion). '
              'Pass vectors/colours as Vec2/Vec3/Vec4 (not cc.Color, which is 8-bit and clamps to 0..1).',
    'textures': 'Set <sampler>_srgb = 1 when the bound texture is sRGB (Urho texture XML <srgb enable="true"/>), '
                'else 0. Filter/wrap come from the Cocos texture itself (pit_height: bilinear + clamp).',
    'cull': 'Urho material cullMode CULL_CCW->back, CULL_CW->front, CULL_NONE->none: '
            'material.overridePipelineStates({ rasterizerState: { cullMode } }, 0) (and pass 1 = forward-add). '
            'shadowCullMode -> the shadow-caster pass (last pass), Cocos default front.',
    'shadows': 'Drawable castShadows -> MeshRenderer.shadowCastingMode ON/OFF; receiveShadows -> '
               'MeshRenderer.receiveShadow. Transparent BLGL techniques and urho-unlit have no shadow-caster pass.',
    'depthBias': 'not used by the game; Cocos WebGL never enables POLYGON_OFFSET_FILL, so rasterizer depthBias has no effect',
    'surfaceShaderOverridesUrhoParams': 'Once SetSurfaceShader succeeds, UrhoX ignores MatDiffColor/Metallic/... on that '
                                        'material; only BLGL uniforms apply.',
}


# ---------------------------------------------------------------------------
# Meta / mapping output

def write_if_changed(path, text):
    old = open(path, encoding='utf-8').read() if os.path.exists(path) else None
    if old != text:
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)
        print('wrote', os.path.relpath(path, PROJECT))
    return path


def ensure_meta(path, importer, ver, files, user_data=None):
    meta = path + '.meta'
    data = {}
    if os.path.exists(meta):
        try:
            data = json.load(open(meta, encoding='utf-8'))
        except ValueError:
            data = {}
    out = {'ver': ver, 'importer': importer, 'imported': True,
           'uuid': data.get('uuid') or str(uuid.uuid4()), 'files': files, 'subMetas': {},
           'userData': data.get('userData', user_data if user_data is not None else {})}
    write_if_changed(meta, json.dumps(out, indent=2) + '\n')
    return out['uuid']


def shader_mapping(t, effect, index):
    s = t.shader
    uni = {}
    for u in s.uniforms:
        uni[u['name']] = {'prop': u['name'], 'type': u['type'], 'default': u['default'],
                          'slot': t.targets[u['name']]}
        if 'source_color' in u['hints']:
            uni[u['name']]['hint'] = 'source_color (value is used as-is: linear, like UrhoX)'
    for sm in s.samplers:
        uni[sm['srgb_prop']] = {'prop': sm['srgb_prop'], 'type': 'float', 'default': sm['srgb_default'],
                                'slot': t.targets[sm['srgb_prop']],
                                'note': 'generated: 1 = decode %s as sRGB (texture XML <srgb enable="true"/>), 0 = linear'
                                        % sm['name']}
    smp = {sm['name']: {'prop': sm['name'], 'defaultTexture': sm['default_tex'], 'slot': sm['slot'],
                        'srgbProp': sm['srgb_prop'], 'hints': sm['hints'],
                        'stages': [st for st, lst in (('vs', t.vs_samplers), ('fs', t.fs_samplers))
                                   if sm['name'] in lst]}
           for sm in s.samplers}
    passes = []
    for ph in t.passes:
        p = {'phase': ph}
        if ph == 'default':
            p.update(cull=s.cull, depthTest=s.depth_test, depthWrite=s.depth_write,
                     blend={'blend_mix': 'src_alpha/one_minus_src_alpha', 'blend_add': 'src_alpha/one',
                            'blend_premul_alpha': 'one/one_minus_src_alpha'}.get(s.blend, 'none'))
        elif ph == 'forward-add':
            p.update(cull=s.cull, depthWrite=False, blend='src_alpha/one' if s.blend else 'one/one',
                     depthFunc='less_equal' if s.blend else 'equal')
        else:
            p.update(cull='none' if s.cull == 'none' else 'front')
        passes.append(p)
    inputs = ['position', 'normal', 'uv']
    if t.uses_tangent:
        inputs.append('tangent')
    if t.uses_color:
        inputs.append('color')
    notes = list(s.notes)
    if t.uses_time:
        notes.append('TIME = cc_time.x (seconds since game start, not Urho scene time)')
    if t.uses_tangent:
        notes.append('needs tangents (a_tangent, w = handedness); if absent a +X Gram-Schmidt tangent is used')
    if t.uses_color:
        notes.append('reads COLOR: mesh must carry a_color (raw values, no sRGB decode); missing a_color reads (0,0,0,1)')
    if s.blend:
        notes.append('transparent (%s): no shadow-caster pass' % s.blend)
    return {
        'effect': effect, 'effectPath': 'effects/' + effect, 'technique': index,
        'techniqueName': s.tech_name, 'blglId': index + 1,
        'shadingModel': 'unlit' if s.unlit else 'pbr', 'renderMode': s.render_mode,
        'passes': passes, 'castShadowPass': 'shadow-caster' in t.passes,
        'uniforms': uni, 'samplers': smp, 'defines': {}, 'vertexInputs': inputs,
        'vertexStage': t.has_vertex, 'usesTime': t.uses_time, 'usesCamera': t.uses_camera,
        'notes': notes,
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--source', default=DEFAULT_SOURCE, help='radish-pulling-simulator root')
    ap.add_argument('--all', action='store_true', help='translate every shader, not only those in use')
    ap.add_argument('--check', action='store_true', help='translate but write nothing')
    args = ap.parse_args()

    blgl_root = os.path.join(args.source, 'assets', 'Shaders', 'BLGL')
    found = []
    for root, _, files in os.walk(blgl_root):
        for fn in files:
            if fn.endswith('.shader'):
                rel = os.path.relpath(os.path.join(root, fn), os.path.join(args.source, 'assets')).replace(os.sep, '/')
                found.append(rel)
    if not args.all:
        inv = json.load(open(os.path.join(PROJECT, 'docs', 'port', 'inventory.json'), encoding='utf-8'))
        used = {k for k in inv['assets'] if k.startswith('Shaders/BLGL/') and k.endswith('.shader')}
        missing = used - set(found)
        if missing:
            raise SystemExit('inventory lists shaders that do not exist: %s' % sorted(missing))
        found = [r for r in found if r in used]
    found.sort(key=lambda r: r.lower())

    macros = load_cocos_macros()
    lit, unlit, failed = [], [], []
    for rel in found:
        try:
            sh = Shader(os.path.join(args.source, 'assets', rel), rel)
            t = translate(sh, macros)
        except BlglError as e:
            failed.append('%s: %s' % (rel, e))
            continue
        (unlit if sh.unlit else lit).append(t)
    if failed:
        raise SystemExit('translation failed:\n  ' + '\n  '.join(failed))

    effects = {}
    for kind, items in (('lit', lit), ('unlit', unlit)):
        if items:
            effects['blgl-' + kind] = build_effect(kind, items)
    if args.check:
        for name, text in effects.items():
            print('%s: %d techniques, %d bytes' % (name, text.count('\n  - name: '), len(text)))
        return

    os.makedirs(EFFECT_DIR, exist_ok=True)
    ensure_meta(EFFECT_DIR, 'directory', '1.2.0', [])
    uuids = {}
    for name, text in effects.items():
        path = os.path.join(EFFECT_DIR, name + '.effect')
        write_if_changed(path, text)
        uuids[name] = ensure_meta(path, 'effect', '1.7.1', ['.json'])
    for extra in ('urho-pbr', 'urho-unlit'):
        p = os.path.join(EFFECT_DIR, extra + '.effect')
        if os.path.exists(p):
            uuids[extra] = ensure_meta(p, 'effect', '1.7.1', ['.json'])

    mapping = {
        'version': 1,
        'generator': 'runtime/shaders/blgl2cocos.py',
        'lookup': ('Key = the exact path the Lua passes (SetSurfaceShader("Shaders/BLGL/X.shader") or '
                   'cache:GetResource("Technique", "Techniques/...xml")). Load the EffectAsset with '
                   'resources.load(entry.effectPath, EffectAsset) (bundle "resources"; effectPath has no extension), '
                   'then material.initialize({ effectAsset, technique: entry.technique, defines: entry.defines }). '
                   'Set uniforms by entry.uniforms[name].prop and textures by entry.samplers[name].prop. '
                   'Effect names are unique in the project (effects/blgl-lit, effects/blgl-unlit, '
                   'effects/urho-pbr, effects/urho-unlit).'),
        'effects': {name: {'effectPath': 'effects/' + name, 'uuid': uuids.get(name)} for name in sorted(uuids)},
        'shaders': {},
        'techniques': {},
    }
    for kind, items in (('lit', lit), ('unlit', unlit)):
        for i, t in enumerate(items):
            mapping['shaders'][t.shader.rel] = shader_mapping(t, 'blgl-' + kind, i)
    mapping['techniques'] = urho_techniques()
    mapping['conventions'] = CONVENTIONS
    write_if_changed(MAPPING, json.dumps(mapping, indent=2, ensure_ascii=False) + '\n')
    print('%d lit + %d unlit BLGL shaders' % (len(lit), len(unlit)))


if __name__ == '__main__':
    main()
