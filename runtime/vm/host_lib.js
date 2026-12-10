// Emscripten JS library: the imports used by host.c. LuaVM.ts installs the
// handlers on the Module object (Module.luavmDispatch / Module.luavmModule).
addToLibrary({
  // (id, argc) -> result count, or -1 when the JS function threw (message in slot 0)
  luavm_host_dispatch__sig: 'iii',
  luavm_host_dispatch: (id, argc) => Module['luavmDispatch'](id, argc),

  // (namePtr, nameLen) -> -1 if not in the module map; else 0 and slot 0 holds a
  // malloc'd (ptr, len) copy of the source that host.c frees after loading.
  luavm_host_module__sig: 'iii',
  luavm_host_module: (name, len) => Module['luavmModule'](name, len),
});
