// esbuild 把 examples/jsm 里的 `from 'three'` 指到这里，只带用到的 three 源模块。
export { BoxGeometry } from 'three/src/geometries/BoxGeometry.js'
export { BufferGeometry } from 'three/src/core/BufferGeometry.js'
export { Float32BufferAttribute } from 'three/src/core/BufferAttribute.js'
export { Line3 } from 'three/src/math/Line3.js'
export { Plane } from 'three/src/math/Plane.js'
export { Triangle } from 'three/src/math/Triangle.js'
export { Vector3 } from 'three/src/math/Vector3.js'
