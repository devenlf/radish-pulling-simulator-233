/*
** host.c - Lua 5.4.5 <-> JS bridge for the radish-pulling-simulator-233 port (see docs/port/RUNTIME.md,
** docs/port/workstreams/vm.md).
**
** Values cross the boundary through one static scratch block in linear memory
** ("slots"): a Float64 per slot for numbers/booleans, an Int32 type tag, and a
** (pointer, length) pair for strings. Lua -> JS strings point straight into the
** Lua string (valid while the value sits on the Lua stack); JS -> Lua strings
** are staged in a growable C buffer (S.strbuf) and copied by lua_pushlstring.
**
** Lua side:  __host.<name>(...)  -> one C closure per registered name, upvalue = id,
**                                   calls the single JS import luavm_host_dispatch(id, argc).
**            __host_ref(fn) / __host_unref(ref)
** JS side:   luavm_call / luavm_callref / luavm_dostring (+ luavm_pop to drop results).
*/

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <emscripten/emscripten.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#define LUAVM_SLOTS 64

enum { T_NIL = 0, T_FLOAT = 1, T_INT = 2, T_BOOL = 3, T_STR = 4, T_OTHER = 5 };

typedef struct Scratch {
  double num[LUAVM_SLOTS];     /* offset 0    */
  int32_t tag[LUAVM_SLOTS];    /* offset 512  */
  int32_t sptr[LUAVM_SLOTS];   /* offset 768  */
  int32_t slen[LUAVM_SLOTS];   /* offset 1024 */
  int32_t strbuf;              /* offset 1280: JS -> C string staging buffer */
  int32_t strcap;              /* offset 1284 */
  int32_t base;                /* offset 1288: stack top to restore after results are read */
  int32_t exitcode;            /* offset 1292: os.exit status of the last failed call, or -1 */
} Scratch;

_Static_assert(sizeof(Scratch) == 1296, "scratch layout is shared with LuaVM.ts");

static Scratch S __attribute__((aligned(16)));

/* JS imports (host_lib.js) */
extern int luavm_host_dispatch(int id, int argc);
extern int luavm_host_module(const char *name, int len);

static lua_State *mainL = NULL;
static lua_State *curL = NULL;   /* thread that is currently inside a host call */
static int refs_idx = LUA_NOREF; /* registry index of the __host_ref table */
static int exit_pending = 0;
static int exit_status = 0;

#define KEY_TRACEBACK "luavm.traceback"
#define KEY_PATH      "luavm.path"


/* ------------------------------------------------------------------------- */
/* Lua -> JS                                                                 */
/* ------------------------------------------------------------------------- */

static int host_trampoline (lua_State *L) {
  int id = (int)lua_tointeger(L, lua_upvalueindex(1));
  int n = lua_gettop(L);
  int i, r;
  lua_State *saved;
  if (n > LUAVM_SLOTS)
    return luaL_error(L, "too many arguments to host function (%d > %d)", n, LUAVM_SLOTS);
  for (i = 0; i < n; i++) {
    switch (lua_type(L, i + 1)) {
      case LUA_TNUMBER:
        S.tag[i] = T_FLOAT;
        S.num[i] = (double)lua_tonumber(L, i + 1);
        break;
      case LUA_TSTRING: {
        size_t len;
        const char *s = lua_tolstring(L, i + 1, &len);
        S.tag[i] = T_STR;
        S.sptr[i] = (int32_t)(uintptr_t)s;
        S.slen[i] = (int32_t)len;
        break;
      }
      case LUA_TBOOLEAN:
        S.tag[i] = T_BOOL;
        S.num[i] = lua_toboolean(L, i + 1);
        break;
      case LUA_TNIL:
        S.tag[i] = T_NIL;
        break;
      default:
        return luaL_typeerror(L, i + 1, "nil/boolean/number/string");
    }
  }
  saved = curL;
  curL = L;
  r = luavm_host_dispatch(id, n);
  curL = saved;
  if (r < 0) {  /* JS threw: message in slot 0 */
    lua_pushlstring(L, (const char *)(uintptr_t)S.sptr[0], (size_t)S.slen[0]);
    return lua_error(L);
  }
  if (r > LUA_MINSTACK) luaL_checkstack(L, r, "too many host results");
  for (i = 0; i < r; i++) {
    switch (S.tag[i]) {
      case T_FLOAT: lua_pushnumber(L, (lua_Number)S.num[i]); break;
      case T_INT: lua_pushinteger(L, (lua_Integer)S.num[i]); break;
      case T_BOOL: lua_pushboolean(L, S.num[i] != 0); break;
      case T_STR: lua_pushlstring(L, (const char *)(uintptr_t)S.sptr[i], (size_t)S.slen[i]); break;
      default: lua_pushnil(L); break;
    }
  }
  return r;
}


static int l_host_ref (lua_State *L) {
  int t = lua_type(L, 1);
  if (t != LUA_TFUNCTION && t != LUA_TTABLE && t != LUA_TUSERDATA)
    return luaL_typeerror(L, 1, "function");
  lua_settop(L, 1);
  lua_rawgeti(L, LUA_REGISTRYINDEX, refs_idx);
  lua_pushvalue(L, 1);
  lua_pushinteger(L, luaL_ref(L, -2));
  return 1;
}


static int l_host_unref (lua_State *L) {
  lua_Integer ref = luaL_checkinteger(L, 1);
  int t;
  lua_rawgeti(L, LUA_REGISTRYINDEX, refs_idx);
  if (ref <= 0 || ref > INT32_MAX) return 0;
  t = lua_rawgeti(L, -1, ref);
  lua_pop(L, 1);
  /* free-list entries are integers; only release slots that hold a live ref */
  if (t == LUA_TFUNCTION || t == LUA_TTABLE || t == LUA_TUSERDATA)
    luaL_unref(L, -1, (int)ref);
  return 0;
}


/* os.exit cannot terminate the page/process; it raises an error that every
** pcall re-raises (via a hook) until control is back in JS. */
static void exit_hook (lua_State *L, lua_Debug *ar) {
  (void)ar;
  if (exit_pending) luaL_error(L, "os.exit(%d)", exit_status);
}

static int l_os_exit (lua_State *L) {
  int status;
  if (lua_isboolean(L, 1))
    status = (lua_toboolean(L, 1) ? EXIT_SUCCESS : EXIT_FAILURE);
  else
    status = (int)luaL_optinteger(L, 1, EXIT_SUCCESS);
  exit_pending = 1;
  exit_status = status;
  /* count hook only: it fires on Lua instructions, never inside C (e.g. msgh) */
  lua_sethook(L, exit_hook, LUA_MASKCOUNT, 1);
  if (mainL != L) lua_sethook(mainL, exit_hook, LUA_MASKCOUNT, 1);
  return luaL_error(L, "os.exit(%d)", status);
}

static void clear_exit (lua_State *L) {
  if (!exit_pending) { S.exitcode = -1; return; }
  S.exitcode = exit_status;
  exit_pending = 0;
  lua_sethook(L, NULL, 0, 0);
  lua_sethook(mainL, NULL, 0, 0);
}


/* ------------------------------------------------------------------------- */
/* Module loading from the JS module map                                     */
/* ------------------------------------------------------------------------- */

/* Same preprocessing as luaL_loadfilex: skip UTF-8 BOM and a first '#' line
** (keeping the newline so line numbers do not shift). */
static int load_source (lua_State *L, const char *src, size_t len, const char *chunkname) {
  const char *p = src, *end = src + len;
  if (len >= 3 && (unsigned char)p[0] == 0xEF && (unsigned char)p[1] == 0xBB &&
      (unsigned char)p[2] == 0xBF)
    p += 3;
  if (p < end && *p == '#') {
    while (p < end && *p != '\n') p++;
    /* p now at '\n' (kept) or end */
  }
  return luaL_loadbufferx(L, p, (size_t)(end - p), chunkname, NULL);
}


/* Searcher placed right after package.preload. For every template in the
** registry path (default "scripts/?.lua;scripts/?/init.lua;?.lua;?/init.lua")
** it asks JS for the source; chunkname is "@<file>" like the file searcher. */
static int searcher_modmap (lua_State *L) {
  const char *name = luaL_checkstring(L, 1);
  const char *path, *tpl, *semi;
  int nmsg = 0;
  lua_settop(L, 1);
  lua_getfield(L, LUA_REGISTRYINDEX, KEY_PATH);           /* 2 */
  path = lua_tostring(L, 2);
  if (path == NULL || *path == '\0') return 0;
  name = luaL_gsub(L, name, ".", LUA_DIRSEP);              /* 3 */
  for (tpl = path; ; tpl = semi + 1) {
    semi = strchr(tpl, ';');
    if (semi == NULL) semi = tpl + strlen(tpl);
    if (semi > tpl) {
      const char *filename;
      luaL_checkstack(L, 3, "too many module path templates");
      lua_pushlstring(L, tpl, (size_t)(semi - tpl));
      filename = luaL_gsub(L, lua_tostring(L, -1), LUA_PATH_MARK, name);
      lua_remove(L, -2);
      if (luavm_host_module(filename, (int)strlen(filename)) >= 0) {
        char *src = (char *)(uintptr_t)S.sptr[0];
        size_t len = (size_t)S.slen[0];
        int status;
        lua_pushfstring(L, "@%s", filename);
        status = load_source(L, src, len, lua_tostring(L, -1));
        free(src);
        if (status == LUA_OK) {
          lua_pushstring(L, filename);
          return 2;
        }
        return luaL_error(L, "error loading module '%s' from file '%s':\n\t%s",
                          lua_tostring(L, 1), filename, lua_tostring(L, -1));
      }
      lua_pushfstring(L, "%sno module source '%s'", nmsg ? "\n\t" : "", filename);
      lua_remove(L, -2);
      nmsg++;
    }
    if (*semi == '\0') break;
  }
  lua_concat(L, nmsg);
  return 1;
}


/* ------------------------------------------------------------------------- */
/* Setup                                                                     */
/* ------------------------------------------------------------------------- */

static int init_protected (lua_State *L) {
  int n, i;
  luaL_openlibs(L);

  lua_newtable(L);
  refs_idx = luaL_ref(L, LUA_REGISTRYINDEX);

  lua_newtable(L);
  lua_setglobal(L, "__host");
  lua_pushcfunction(L, l_host_ref);
  lua_setglobal(L, "__host_ref");
  lua_pushcfunction(L, l_host_unref);
  lua_setglobal(L, "__host_unref");

  lua_getglobal(L, "os");
  lua_pushcfunction(L, l_os_exit);
  lua_setfield(L, -2, "exit");
  lua_pop(L, 1);

  lua_pushliteral(L, "scripts/?.lua;scripts/?/init.lua;?.lua;?/init.lua");
  lua_setfield(L, LUA_REGISTRYINDEX, KEY_PATH);

  /* package.searchers: preload, modmap, Lua file, C, Croot */
  lua_getglobal(L, "package");
  lua_getfield(L, -1, "searchers");
  n = (int)lua_rawlen(L, -1);
  for (i = n; i >= 2; i--) {
    lua_rawgeti(L, -1, i);
    lua_rawseti(L, -2, i + 1);
  }
  lua_pushcfunction(L, searcher_modmap);
  lua_rawseti(L, -2, 2);
  lua_pop(L, 2);
  return 0;
}


EMSCRIPTEN_KEEPALIVE Scratch *luavm_scratch (void) {
  return &S;
}


EMSCRIPTEN_KEEPALIVE int luavm_strbuf_reserve (int size) {
  if (size > S.strcap) {
    int cap = S.strcap > 0 ? S.strcap : 4096;
    char *p;
    while (cap < size) cap *= 2;
    p = (char *)realloc((void *)(uintptr_t)S.strbuf, (size_t)cap);
    if (p == NULL) return 0;
    S.strbuf = (int32_t)(uintptr_t)p;
    S.strcap = cap;
  }
  return S.strbuf;
}


/* Returns 1 on success. gcmode: 0 incremental (default of lua_newstate), 1 generational
** (what the standalone lua.c interpreter uses). */
EMSCRIPTEN_KEEPALIVE int luavm_init (int gcmode) {
  lua_State *L;
  if (mainL != NULL) return 0;
  S.exitcode = -1;
  if (!luavm_strbuf_reserve(64 * 1024)) return 0;
  L = luaL_newstate();
  if (L == NULL) return 0;
  lua_pushcfunction(L, init_protected);
  if (lua_pcall(L, 0, 0, 0) != LUA_OK) {
    lua_close(L);
    return 0;
  }
  if (gcmode == 1) lua_gc(L, LUA_GCGEN, 0, 0);
  else lua_gc(L, LUA_GCINC, 0, 0, 0);
  mainL = curL = L;
  return 1;
}


EMSCRIPTEN_KEEPALIVE void luavm_close (void) {
  if (mainL != NULL) {
    lua_close(mainL);
    mainL = curL = NULL;
  }
}


EMSCRIPTEN_KEEPALIVE void luavm_set_path (const char *path, int len) {
  lua_State *L = curL;
  if (!lua_checkstack(L, 1)) return;
  lua_pushlstring(L, path, (size_t)len);
  lua_setfield(L, LUA_REGISTRYINDEX, KEY_PATH);
}


EMSCRIPTEN_KEEPALIVE int luavm_register (const char *name, int len, int id) {
  lua_State *L = curL;
  if (!lua_checkstack(L, 3)) return 0;
  lua_getglobal(L, "__host");
  if (!lua_istable(L, -1)) {
    lua_pop(L, 1);
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_setglobal(L, "__host");
  }
  lua_pushlstring(L, name, (size_t)len);
  lua_pushinteger(L, id);
  lua_pushcclosure(L, host_trampoline, 1);
  lua_rawset(L, -3);
  lua_pop(L, 1);
  return 1;
}


/* ------------------------------------------------------------------------- */
/* JS -> Lua                                                                 */
/* ------------------------------------------------------------------------- */

/* Message handler: like lua.c's msghandler, but the traceback is stored aside
** (registry) so JS gets message and traceback separately. */
static int msgh (lua_State *L) {
  const char *msg = lua_tostring(L, 1);
  if (msg == NULL) {
    if (luaL_callmeta(L, 1, "__tostring") && lua_type(L, -1) == LUA_TSTRING)
      msg = lua_tostring(L, -1);
    else
      msg = lua_pushfstring(L, "(error object is a %s value)", luaL_typename(L, 1));
  }
  luaL_traceback(L, L, NULL, 1);
  lua_setfield(L, LUA_REGISTRYINDEX, KEY_TRACEBACK);
  lua_pushstring(L, msg);
  return 1;
}


static void push_slots (lua_State *L, int n) {
  int i;
  for (i = 0; i < n; i++) {
    switch (S.tag[i]) {
      case T_FLOAT: lua_pushnumber(L, (lua_Number)S.num[i]); break;
      case T_INT: lua_pushinteger(L, (lua_Integer)S.num[i]); break;
      case T_BOOL: lua_pushboolean(L, S.num[i] != 0); break;
      case T_STR: lua_pushlstring(L, (const char *)(uintptr_t)S.sptr[i], (size_t)S.slen[i]); break;
      default: lua_pushnil(L); break;
    }
  }
}


/* Results of the last successful call: stack [res_first, res_first + res_n). */
static int res_first = 0, res_n = 0;

/* Describe stack values [first, first+n) in the slots (n <= LUAVM_SLOTS). Strings
** point into Lua memory and stay valid until luavm_pop(). */
static void fill_slots (lua_State *L, int first, int n) {
  int i;
  for (i = 0; i < n; i++) {
    int idx = first + i;
    switch (lua_type(L, idx)) {
      case LUA_TNIL: S.tag[i] = T_NIL; break;
      case LUA_TBOOLEAN: S.tag[i] = T_BOOL; S.num[i] = lua_toboolean(L, idx); break;
      case LUA_TNUMBER:
        if (lua_isinteger(L, idx)) { S.tag[i] = T_INT; S.num[i] = (double)lua_tointeger(L, idx); }
        else { S.tag[i] = T_FLOAT; S.num[i] = (double)lua_tonumber(L, idx); }
        break;
      case LUA_TSTRING: {
        size_t len;
        const char *s = lua_tolstring(L, idx, &len);
        S.tag[i] = T_STR;
        S.sptr[i] = (int32_t)(uintptr_t)s;
        S.slen[i] = (int32_t)len;
        break;
      }
      default: S.tag[i] = T_OTHER; break;
    }
  }
}

static int write_results (lua_State *L, int first, int n) {
  res_first = first;
  res_n = n;
  fill_slots(L, first, n < LUAVM_SLOTS ? n : LUAVM_SLOTS);
  return n;
}

/* More than LUAVM_SLOTS results: describe results [offset, offset + LUAVM_SLOTS). */
EMSCRIPTEN_KEEPALIVE int luavm_fetch (int offset) {
  int n = res_n - offset;
  if (n > LUAVM_SLOTS) n = LUAVM_SLOTS;
  if (n <= 0) return 0;
  fill_slots(curL, res_first + offset, n);
  return n;
}


/* Error on top of the stack (already a string, from msgh or the loader). */
static int write_error (lua_State *L, int with_traceback) {
  size_t len;
  const char *s = lua_tolstring(L, -1, &len);
  if (s == NULL) { lua_pushliteral(L, "(error object is not a string)"); s = lua_tolstring(L, -1, &len); }
  S.tag[0] = T_STR;
  S.sptr[0] = (int32_t)(uintptr_t)s;
  S.slen[0] = (int32_t)len;
  if (with_traceback) lua_getfield(L, LUA_REGISTRYINDEX, KEY_TRACEBACK);
  else lua_pushliteral(L, "");
  s = lua_tolstring(L, -1, &len);
  if (s == NULL) { lua_pop(L, 1); lua_pushliteral(L, ""); s = lua_tolstring(L, -1, &len); }
  S.tag[1] = T_STR;
  S.sptr[1] = (int32_t)(uintptr_t)s;
  S.slen[1] = (int32_t)len;
  clear_exit(L);
  return -1;
}


/* Runs the function at base+2 (msgh at base+1) with nargs arguments above it.
** S.base is written last: nested calls made while Lua runs overwrite it. */
static int run (lua_State *L, int base, int nargs) {
  int status = lua_pcall(L, nargs, LUA_MULTRET, base + 1);
  int r;
  if (status != LUA_OK) r = write_error(L, status != LUA_ERRMEM);
  else if (exit_pending) {  /* os.exit() swallowed by a pcall right before returning */
    lua_pushfstring(L, "os.exit(%d)", exit_status);
    r = write_error(L, 0);
  }
  else {
    S.exitcode = -1;
    r = write_results(L, base + 2, lua_gettop(L) - (base + 1));
  }
  S.base = base;
  return r;
}

static int fail (lua_State *L, int base, const char *msg, int with_traceback) {
  int r;
  if (msg != NULL) lua_pushstring(L, msg);
  r = write_error(L, with_traceback);
  S.base = base;
  return r;
}


/* Protected part of luavm_call: copy path + args out of the scratch first
** (resolving may run metamethods that make host calls), then resolve. */
static int resolve_call (lua_State *L) {
  const char *p = (const char *)lua_touserdata(L, 1);
  size_t len = (size_t)lua_tointeger(L, 2);
  int nargs = (int)lua_tointeger(L, 3);
  const char *seg, *end, *full;
  lua_settop(L, 0);
  luaL_checkstack(L, nargs + 4, "too many arguments");
  full = lua_pushlstring(L, p, len);          /* 1: path */
  lua_pushnil(L);                              /* 2: function placeholder */
  push_slots(L, nargs);                        /* 3..: args */
  lua_pushglobaltable(L);
  seg = full; end = full + len;
  for (;;) {
    const char *dot = (const char *)memchr(seg, '.', (size_t)(end - seg));
    size_t n = dot ? (size_t)(dot - seg) : (size_t)(end - seg);
    if (!lua_istable(L, -1)) {
      if (!lua_getmetatable(L, -1)) {
        const char *tn = luaL_typename(L, -1);
        lua_pushlstring(L, full, (size_t)(seg - full - 1));
        return luaL_error(L, "cannot call '%s': '%s' is a %s value", full, lua_tostring(L, -1), tn);
      }
      lua_pop(L, 1);  /* metatable */
    }
    lua_pushlstring(L, seg, n);
    lua_gettable(L, -2);
    lua_remove(L, -2);
    if (!dot) break;
    seg = dot + 1;
  }
  lua_replace(L, 2);
  lua_remove(L, 1);
  return 1 + nargs;
}


EMSCRIPTEN_KEEPALIVE int luavm_call (const char *path, int len, int nargs) {
  lua_State *L = curL;
  int base = lua_gettop(L), status;
  if (!lua_checkstack(L, nargs + 8)) return fail(L, base, "stack overflow", 0);
  lua_pushcfunction(L, msgh);                  /* base+1 */
  lua_pushcfunction(L, resolve_call);
  lua_pushlightuserdata(L, (void *)path);
  lua_pushinteger(L, len);
  lua_pushinteger(L, nargs);
  status = lua_pcall(L, 3, LUA_MULTRET, base + 1);
  if (status != LUA_OK) return fail(L, base, NULL, status != LUA_ERRMEM);
  return run(L, base, lua_gettop(L) - (base + 2));
}


EMSCRIPTEN_KEEPALIVE int luavm_callref (int ref, int nargs) {
  lua_State *L = curL;
  int base = lua_gettop(L), t;
  if (!lua_checkstack(L, nargs + 8)) return fail(L, base, "stack overflow", 0);
  lua_pushcfunction(L, msgh);                  /* base+1 */
  lua_rawgeti(L, LUA_REGISTRYINDEX, refs_idx);
  t = lua_rawgeti(L, -1, ref);
  lua_remove(L, -2);
  if (ref <= 0 || (t != LUA_TFUNCTION && t != LUA_TTABLE && t != LUA_TUSERDATA)) {
    lua_pushfstring(L, "invalid host ref %d", ref);
    return fail(L, base, NULL, 0);
  }
  push_slots(L, nargs);
  return run(L, base, nargs);
}


EMSCRIPTEN_KEEPALIVE int luavm_dostring (const char *code, int len, const char *chunkname) {
  lua_State *L = curL;
  int base = lua_gettop(L);
  if (!lua_checkstack(L, 8)) return fail(L, base, "stack overflow", 0);
  lua_pushcfunction(L, msgh);                  /* base+1 */
  if (luaL_loadbufferx(L, code, (size_t)len, chunkname, NULL) != LUA_OK)
    return fail(L, base, NULL, 0);
  return run(L, base, 0);
}


EMSCRIPTEN_KEEPALIVE void luavm_pop (void) {
  lua_settop(curL, S.base);
}


EMSCRIPTEN_KEEPALIVE void luavm_unref (int ref) {
  lua_State *L = curL;
  int t;
  if (ref <= 0 || !lua_checkstack(L, 2)) return;
  lua_rawgeti(L, LUA_REGISTRYINDEX, refs_idx);
  t = lua_rawgeti(L, -1, ref);
  lua_pop(L, 1);
  if (t == LUA_TFUNCTION || t == LUA_TTABLE || t == LUA_TUSERDATA) luaL_unref(L, -1, ref);
  lua_pop(L, 1);
}


/* lua_gc wrapper. what: LUA_GCSTOP..LUA_GCINC; returns the lua_gc result. */
EMSCRIPTEN_KEEPALIVE int luavm_gc (int what, int a, int b, int c) {
  if (mainL == NULL) return 0;
  switch (what) {
    case LUA_GCSTEP: return lua_gc(mainL, what, a);
    case LUA_GCINC: return lua_gc(mainL, what, a, b, c);
    case LUA_GCGEN: return lua_gc(mainL, what, a, b);
    default: return lua_gc(mainL, what);
  }
}
