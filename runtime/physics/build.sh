#!/usr/bin/env bash
# Build Bullet 2.86.1 (the version Urho3D 1.8 ships; official tarball, unpatched) + glue.cpp into
# runtime/physics/dist/bullet.js (emscripten MODULARIZE factory `createBulletPhysics`, wasm embedded,
# web + node, classic script).
#
#   runtime/physics/build.sh            build + verify
#   runtime/physics/build.sh --verify   verify the existing dist only
#   OPT=-Os runtime/physics/build.sh    override the optimisation level (default below)
#
# Uses the local emsdk in .cache/emsdk (same install/activation as runtime/vm/build.sh).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
EMSDK_VERSION=5.0.7   # last emscripten line that still targets Chrome < 85 (6.x requires 85+)
EMSDK="$ROOT/.cache/emsdk"
BULLET_VERSION=2.86.1
BULLET_URL="https://github.com/bulletphysics/bullet3/archive/refs/tags/$BULLET_VERSION.tar.gz"
BULLET_SHA=c058b2e4321ba6adaa656976c1a138c07b18fc03b29f5b82880d5d8228fbf059
WORK="$ROOT/.cache/bullet"
OUT="$HERE/dist/bullet.js"
# -O3 vs -Os measured on this module (see dist/BUILD.txt / docs/port/workstreams/physics.md):
# -Os is smaller with no measurable physStep / raycast cost.
OPT="${OPT:--Os}"

if [ "${1:-}" = "--verify" ]; then
  exec node "$HERE/verify.mjs" "$OUT"
fi

# ---- emsdk ---------------------------------------------------------------------------
if [ ! -x "$EMSDK/upstream/emscripten/emcc" ]; then
  echo "installing emsdk $EMSDK_VERSION into $EMSDK (log: $ROOT/.cache/emsdk-install.log)"
  mkdir -p "$ROOT/.cache"
  [ -d "$EMSDK/.git" ] || git clone --depth 1 https://github.com/emscripten-core/emsdk.git "$EMSDK"
  (cd "$EMSDK" && ./emsdk install "$EMSDK_VERSION" && ./emsdk activate "$EMSDK_VERSION") \
    > "$ROOT/.cache/emsdk-install.log" 2>&1
fi
export EM_CONFIG="$EMSDK/.emscripten"
export PATH="$EMSDK/upstream/emscripten:$EMSDK/upstream/bin:$PATH"
# .cache/emsdk may be a symlink into a sibling project: keep emscripten's system-library cache
# (and its sanity stamp, which embeds this project's path) inside this project, and do not let
# Python write __pycache__ into the emsdk tree.
export EM_CACHE="$ROOT/.cache/emcache"
export PYTHONDONTWRITEBYTECODE=1
EMCC_VERSION=$(emcc --version | head -1)
case "$EMCC_VERSION" in
  *" $EMSDK_VERSION "*) ;;
  *) echo "expected emcc $EMSDK_VERSION, got: $EMCC_VERSION" >&2; exit 1 ;;
esac

# ---- Bullet sources ---------------------------------------------------------------------
mkdir -p "$ROOT/.cache/download" "$WORK" "$HERE/dist"
TARBALL="$ROOT/.cache/download/bullet3-$BULLET_VERSION.tar.gz"
[ -f "$TARBALL" ] || curl -fsSL -o "$TARBALL" "$BULLET_URL"
(cd "$ROOT/.cache/download" && echo "$BULLET_SHA  bullet3-$BULLET_VERSION.tar.gz" | shasum -a 256 -c - >/dev/null) \
  || { echo "sha256 mismatch for $TARBALL" >&2; exit 1; }
rm -rf "$WORK/bullet3-$BULLET_VERSION"
tar xzf "$TARBALL" -C "$WORK" "bullet3-$BULLET_VERSION/src" "bullet3-$BULLET_VERSION/LICENSE.txt" "bullet3-$BULLET_VERSION/VERSION"
SRC="$WORK/bullet3-$BULLET_VERSION/src"

# Only LinearMath + BulletCollision (broadphase, dispatch incl. btGhostObject/btInternalEdgeUtility,
# shapes, narrowphase) + BulletDynamics (Dynamics, ConstraintSolver, Character). Not compiled:
# Gimpact, SoftBody, Featherstone/multibody, Vehicle, MLCPSolvers, InverseDynamics, Bullet3*, Extras,
# the multithreaded *Mt worlds, the world importer. Objects go into a static archive so the linker
# only pulls the members that are referenced (plus wasm-ld --gc-sections).
SOURCES=()   # relative to $SRC
for d in LinearMath BulletCollision/BroadphaseCollision BulletCollision/CollisionDispatch \
         BulletCollision/CollisionShapes BulletCollision/NarrowPhaseCollision \
         BulletDynamics/Dynamics BulletDynamics/ConstraintSolver BulletDynamics/Character; do
  for f in "$SRC/$d"/*.cpp; do
    case "$(basename "$f")" in
      *Mt.cpp|btCollisionWorldImporter.cpp) ;;
      *) SOURCES+=("$d/$(basename "$f")") ;;
    esac
  done
done

# ---- compile + link -------------------------------------------------------------------
# Single precision (no BT_USE_DOUBLE_PRECISION), as Urho. BT_NO_PROFILE: no CProfileManager timing
# calls inside stepSimulation (no behavioural effect). NDEBUG: btAssert/assert compiled out.
CXXFLAGS=("$OPT" -std=c++11 -DNDEBUG -DBT_NO_PROFILE=1 -fno-exceptions -fno-rtti -mno-simd128
          -Wno-unused-but-set-variable -Wno-deprecated-declarations -Wno-unused-variable -Wno-shadow)
OBJ="$WORK/obj"
rm -rf "$OBJ" && mkdir -p "$OBJ"
export BT_SRC="$SRC" BT_OBJ="$OBJ" BT_FLAGS="${CXXFLAGS[*]}"   # flags contain no spaces
printf '%s\0' "${SOURCES[@]}" \
  | xargs -0 -n 1 -P "$(sysctl -n hw.ncpu 2>/dev/null || nproc)" \
      sh -c 'exec em++ $BT_FLAGS -I"$BT_SRC" -c "$BT_SRC/$1" -o "$BT_OBJ/$(echo "$1" | tr / _).o"' sh \
      2> "$WORK/compile.log" \
  || { cat "$WORK/compile.log" >&2; exit 1; }
rm -f "$WORK/libbullet.a"
emar rcs "$WORK/libbullet.a" "$OBJ"/*.o

EXPORTS=_phys_scratch,_phys_hits_ptr,_phys_world_new,_phys_world_free,_phys_set_gravity,_phys_step,_phys_stats
EXPORTS+=,_phys_mesh_begin,_phys_mesh_end,_phys_mesh_free
EXPORTS+=,_phys_body_new,_phys_body_free,_phys_body_set_transform,_phys_body_get_transform,_phys_body_set_layer_mask
EXPORTS+=,_phys_body_set_factors,_phys_body_clear_shapes,_phys_body_add_box,_phys_body_add_sphere
EXPORTS+=,_phys_body_add_capsule,_phys_body_add_cylinder,_phys_body_add_trimesh
EXPORTS+=,_phys_kcc_new,_phys_kcc_free,_phys_kcc_set_params,_phys_kcc_set_layer_mask,_phys_kcc_set_walk
EXPORTS+=,_phys_kcc_jump,_phys_kcc_apply_impulse,_phys_kcc_on_ground,_phys_kcc_can_jump
EXPORTS+=,_phys_kcc_set_linear_velocity,_phys_kcc_get_linear_velocity,_phys_kcc_set_angular_velocity
EXPORTS+=,_phys_kcc_get_angular_velocity,_phys_kcc_warp,_phys_kcc_get_position
EXPORTS+=,_phys_raycast_single,_phys_raycast_all,_malloc,_free
LDFLAGS=(
  "$OPT"
  -sMODULARIZE=1 -sEXPORT_NAME=createBulletPhysics -sEXPORT_ES6=0
  -sSINGLE_FILE=1 -sSINGLE_FILE_BINARY_ENCODE=0
  -sENVIRONMENT=web,node
  -sMIN_CHROME_VERSION=80 -sMIN_SAFARI_VERSION=150000 -sMIN_FIREFOX_VERSION=68
  -sWASM_BIGINT=0 -sSUPPORT_LONGJMP=0 -sDISABLE_EXCEPTION_CATCHING=1
  -sALLOW_MEMORY_GROWTH=1 -sINITIAL_MEMORY=16MB -sSTACK_SIZE=512KB
  -sFILESYSTEM=0 -sEXIT_RUNTIME=0 -sNODEJS_CATCH_EXIT=0 -sNODEJS_CATCH_REJECTION=0
  -sDYNAMIC_EXECUTION=0 -sTEXTDECODER=2
  -sEXPORTED_FUNCTIONS="$EXPORTS"
  -sEXPORTED_RUNTIME_METHODS=HEAPF32,HEAP32
  -Wl,--gc-sections
  --extern-post-js "$HERE/post.js"
  --no-entry
)
em++ "${CXXFLAGS[@]}" -I"$SRC" "$HERE/glue.cpp" "$WORK/libbullet.a" "${LDFLAGS[@]}" -o "$WORK/bullet.js"
cp "$WORK/bullet.js" "$OUT"

SIZE=$(wc -c < "$OUT" | tr -d ' ')
GZ=$(gzip -9 -c "$OUT" | wc -c | tr -d ' ')
cat > "$HERE/dist/BUILD.txt" <<EOF
bullet.js  built $(date -u +%Y-%m-%dT%H:%M:%SZ)
bullet     $BULLET_VERSION ($BULLET_URL, sha256 $BULLET_SHA), unpatched, single precision
emcc       $EMCC_VERSION
cxxflags   ${CXXFLAGS[*]}
ldflags    ${LDFLAGS[*]//$ROOT\//}
opt        $OPT (measured 2026-12-05, KCC circle on 5000 tris, Node 26 / V8: -O3 532655 B, gzip 214352, ~12.9 us/step;
           -Os 428907 B, gzip 184094, ~11.7 us/step; -Oz 345899 B, gzip 150992, ~18.5 us/step; -Os -flto 428294 B)
sources    ${#SOURCES[@]} Bullet .cpp (LinearMath, BulletCollision/{BroadphaseCollision,CollisionDispatch,CollisionShapes,NarrowPhaseCollision}, BulletDynamics/{Dynamics,ConstraintSolver,Character}) + runtime/physics/glue.cpp
glue.cpp   sha256 $(shasum -a 256 "$HERE/glue.cpp" | cut -d' ' -f1)
size       bullet.js $SIZE B, gzip -9 $GZ B
bullet.js  sha256 $(shasum -a 256 "$OUT" | cut -d' ' -f1)
EOF
echo "built $OUT ($SIZE bytes, gzip $GZ)"

node "$HERE/verify.mjs" "$OUT" | tee -a "$HERE/dist/BUILD.txt"
exit "${PIPESTATUS[0]}"
