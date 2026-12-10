// Appended after the UMD export: when loaded with a classic <script> (or as a
// Cocos plugin script that may be wrapped in a function scope) make the factory
// reachable as window.createLuaVM / self.createLuaVM. Node uses require().
if (typeof window === 'object' && window) window['createLuaVM'] = createLuaVM;
else if (typeof self === 'object' && self) self['createLuaVM'] = createLuaVM;
