// Flat C API over Bullet 2.86.1 for assets/scripts/host/PhysicsHost.ts (Lua: __host.phys*).
//
// Semantics follow Urho3D 1.8 (PhysicsWorld / RigidBody / CollisionShape / TriangleMeshData) and the
// rbfx/Lumak KinematicCharacterController that UrhoX uses. Coordinates pass through unchanged.
//
// Handles: positive ints, one counter per kind (world / body / mesh / kcc), never reused; 0 = failure.
// Out-params (vectors, ray hits) go to a static scratch block (phys_scratch) or the ray hit array
// (phys_hits_ptr); the JS side reads them right after the call.
#include <emscripten/emscripten.h>
#include <math.h>
#include <string.h>
#include <new>

#include "btBulletDynamicsCommon.h"
#include "BulletCollision/CollisionDispatch/btGhostObject.h"
#include "BulletCollision/CollisionDispatch/btInternalEdgeUtility.h"
#include "BulletCollision/CollisionShapes/btScaledBvhTriangleMeshShape.h"
#include "BulletCollision/CollisionShapes/btTriangleInfoMap.h"
#include "BulletDynamics/Character/btKinematicCharacterController.h"

#define API extern "C" EMSCRIPTEN_KEEPALIVE

// ---- Urho3D math helpers ---------------------------------------------------------------
static const float URHO_EPS = 0.000001f;                         // M_EPSILON
static const float DEG2RAD = 3.14159265358979323846f / 180.0f;   // M_DEGTORAD
static const float DEFAULT_MARGIN = 0.04f;                       // DEFAULT_COLLISION_MARGIN
static const int QUANTIZE_MAX_TRIANGLES = 1000000;               // CollisionShape.cpp
static inline bool feq(float a, float b) { return a + URHO_EPS >= b && a - URHO_EPS <= b; }  // Urho Equals()

// ---- handle tables --------------------------------------------------------------------
template <class T> struct Table {
  btAlignedObjectArray<T*> v;
  int add(T* p) { if (!v.size()) v.push_back(0); v.push_back(p); return v.size() - 1; }
  T* get(int h) const { return (h > 0 && h < v.size()) ? v[h] : 0; }
  void drop(int h) { if (h > 0 && h < v.size()) v[h] = 0; }
};

struct World;
struct Mesh {
  btTriangleMesh* tm = 0;
  btBvhTriangleMeshShape* shape = 0;
  btTriangleInfoMap* info = 0;
  int tris = 0, refs = 0;
  bool built = false, freed = false;
};
struct Child { btCollisionShape* shape; int mesh; };

// Urho RigidBody: compoundShape_ holds the shapes at their local offsets, shiftedCompoundShape_ the
// same children shifted by the (equal-weight) centre of mass; the btRigidBody uses the shifted
// compound, or its only child directly when that child sits at the origin with identity rotation.
// The struct is the body's btMotionState, like RigidBody (pos/rot = node world transform).
struct Body : public btMotionState {
  World* w = 0;
  int id = 0;
  btRigidBody* body = 0;
  btCompoundShape* compound = 0;
  btCompoundShape* shifted = 0;
  btAlignedObjectArray<Child> children;
  btVector3 pos{0, 0, 0};
  btQuaternion rot{0, 0, 0, 1};
  btVector3 com{0, 0, 0};
  float mass = 0;
  bool kinematic = false, inWorld = false;
  mutable bool simulated = false;
  int layer = 1, mask = 0xffff;

  void getWorldTransform(btTransform& t) const override {
    t.setOrigin(pos + quatRotate(rot, com));
    t.setRotation(rot);
    simulated = true;
  }
  void setWorldTransform(const btTransform& t) override {  // dynamic bodies only (Bullet sync)
    rot = t.getRotation();
    pos = t.getOrigin() - quatRotate(rot, com);
  }
};

struct Kcc {
  World* w = 0;
  btPairCachingGhostObject* ghost = 0;
  btCapsuleShape* shape = 0;
  btKinematicCharacterController* ctl = 0;
  btVector3 offset{0, 0, 0};
  int layer = 1, mask = 0xffff;
};

struct World {
  btDefaultCollisionConfiguration* cfg = 0;
  btCollisionDispatcher* dispatcher = 0;
  btDbvtBroadphase* broadphase = 0;
  btSequentialImpulseConstraintSolver* solver = 0;
  btDiscreteDynamicsWorld* dw = 0;
  btGhostPairCallback* ghostCb = 0;
  int numKcc = 0;
};

static Table<World> g_worlds;
static Table<Body> g_bodies;
static Table<Mesh> g_meshes;
static Table<Kcc> g_kccs;
static float g_scratch[16];

struct Hit { int bid; float px, py, pz, nx, ny, nz, distance, fraction; };
static btAlignedObjectArray<Hit> g_hits;

API float* phys_scratch(void) { return g_scratch; }
API Hit* phys_hits_ptr(void) { return g_hits.size() ? &g_hits[0] : 0; }

// ---- internal-edge contact callback (Urho3D PhysicsWorld CustomMaterialCombinerCallback) ----
static bool CustomMaterialCombinerCallback(btManifoldPoint& cp, const btCollisionObjectWrapper* colObj0Wrap, int partId0,
                                           int index0, const btCollisionObjectWrapper* colObj1Wrap, int partId1, int index1) {
  // btAdjustInternalEdgeContacts does not check the root shape type itself
  int shapeType = colObj1Wrap->getCollisionObject()->getCollisionShape()->getShapeType();
  if (shapeType == SCALED_TRIANGLE_MESH_SHAPE_PROXYTYPE || shapeType == TRIANGLE_MESH_SHAPE_PROXYTYPE ||
      shapeType == MULTIMATERIAL_TRIANGLE_MESH_PROXYTYPE)
    btAdjustInternalEdgeContacts(cp, colObj1Wrap, colObj0Wrap, partId1, index1);
  cp.m_combinedFriction = colObj0Wrap->getCollisionObject()->getFriction() * colObj1Wrap->getCollisionObject()->getFriction();
  cp.m_combinedRestitution =
      colObj0Wrap->getCollisionObject()->getRestitution() * colObj1Wrap->getCollisionObject()->getRestitution();
  return true;
}

// ---- world ----------------------------------------------------------------------------
API int phys_world_new(void) {
  gContactAddedCallback = CustomMaterialCombinerCallback;
  World* w = new World();
  w->cfg = new btDefaultCollisionConfiguration();
  w->dispatcher = new btCollisionDispatcher(w->cfg);
  w->broadphase = new btDbvtBroadphase();
  w->solver = new btSequentialImpulseConstraintSolver();
  w->dw = new btDiscreteDynamicsWorld(w->dispatcher, w->broadphase, w->solver, w->cfg);
  w->dw->setGravity(btVector3(0.0f, -9.81f, 0.0f));
  w->dw->getDispatchInfo().m_useContinuous = true;
  w->dw->getSolverInfo().m_splitImpulse = false;
  w->dw->setSynchronizeAllMotionStates(true);
  w->ghostCb = new btGhostPairCallback();
  w->broadphase->getOverlappingPairCache()->setInternalGhostPairCallback(w->ghostCb);
  return g_worlds.add(w);
}

API void phys_set_gravity(int wid, float x, float y, float z) {
  World* w = g_worlds.get(wid);
  if (w) w->dw->setGravity(btVector3(x, y, z));
}

API void phys_step(int wid, float dt) {
  World* w = g_worlds.get(wid);
  if (w) w->dw->stepSimulation(dt, 0, dt);
}

API int phys_stats(int wid) {
  World* w = g_worlds.get(wid);
  if (!w) return 0;
  g_scratch[0] = (float)w->dw->getNumCollisionObjects();
  g_scratch[1] = (float)w->numKcc;
  return 1;
}

// ---- meshes ---------------------------------------------------------------------------
static void meshDelete(Mesh* m) {
  delete m->shape;
  delete m->info;
  delete m->tm;
  delete m;
}

static void meshRelease(int mid) {
  Mesh* m = g_meshes.get(mid);
  if (!m) return;
  if (--m->refs <= 0 && m->freed) {
    meshDelete(m);
    g_meshes.drop(mid);
  }
}

API int phys_mesh_begin(void) { return g_meshes.add(new Mesh()); }

// tris: n * 9 floats (x1,y1,z1, x2,y2,z2, x3,y3,z3). Like Urho's CustomGeometry TriangleMeshInterface:
// unwelded vertices, sequential 32-bit indices, quantized BVH unless > 1M triangles, internal edge info.
API int phys_mesh_end(int mid, const float* tris, int n) {
  Mesh* m = g_meshes.get(mid);
  if (!m || m->built || m->freed || n < 0) return -1;
  m->built = true;
  m->tris = n;
  if (!n) return 0;
  m->tm = new btTriangleMesh(true, false);
  m->tm->preallocateVertices(n * 9);
  m->tm->preallocateIndices(n * 3);
  for (int i = 0; i < n; i++) {
    const float* t = tris + i * 9;
    m->tm->addTriangle(btVector3(t[0], t[1], t[2]), btVector3(t[3], t[4], t[5]), btVector3(t[6], t[7], t[8]), false);
  }
  m->shape = new btBvhTriangleMeshShape(m->tm, n <= QUANTIZE_MAX_TRIANGLES, true);
  m->info = new btTriangleInfoMap();
  btGenerateInternalEdgeInfo(m->shape, m->info);
  return n;
}

API void phys_mesh_free(int mid) {
  Mesh* m = g_meshes.get(mid);
  if (!m || m->freed) return;
  m->freed = true;
  if (m->refs <= 0) {
    meshDelete(m);
    g_meshes.drop(mid);
  }
}

// ---- rigid bodies ---------------------------------------------------------------------
static void bodyRemoveFromWorld(Body* b) {
  if (b->inWorld) {
    b->w->dw->removeRigidBody(b->body);
    b->inWorld = false;
  }
}

// Urho RigidBody::AddBodyToWorld (flags, activation state, (short) filter casts)
static void bodyAddToWorld(Body* b) {
  int flags = b->body->getCollisionFlags();
  if (b->kinematic) flags |= btCollisionObject::CF_KINEMATIC_OBJECT;
  else flags &= ~btCollisionObject::CF_KINEMATIC_OBJECT;
  b->body->setCollisionFlags(flags);
  b->body->forceActivationState(b->kinematic ? DISABLE_DEACTIVATION : ISLAND_SLEEPING);
  b->w->dw->addRigidBody(b->body, (short)b->layer, (short)b->mask);
  b->inWorld = true;
  if (b->mass > 0.0f) {
    b->body->activate(true);
  } else {
    b->body->setLinearVelocity(btVector3(0, 0, 0));
    b->body->setAngularVelocity(btVector3(0, 0, 0));
  }
}

// node transform -> body world transform (Urho RigidBody::SetTransform / SetPosition)
static void bodyApplyTransform(Body* b) {
  btTransform& wt = b->body->getWorldTransform();
  wt.setRotation(b->rot);
  wt.setOrigin(b->pos + quatRotate(b->rot, b->com));
  // Kinematic bodies keep the previous interpolation transform once simulated, so Bullet derives
  // their velocity from the motion state at the next step (as Urho, which pulls the node transform).
  if (!b->kinematic || !b->simulated) {
    btTransform it = b->body->getInterpolationWorldTransform();
    it.setOrigin(wt.getOrigin());
    it.setRotation(wt.getRotation());
    b->body->setInterpolationWorldTransform(it);
  }
  b->body->updateInertiaTensor();
  if (b->mass > 0.0f) b->body->activate(true);
  if (b->inWorld) b->w->dw->updateSingleAabb(b->body);
}

// Urho RigidBody::UpdateMass
static void bodyUpdateMass(Body* b) {
  int n = b->compound->getNumChildShapes();
  // centre of mass = btCompoundShape::calculatePrincipalAxisTransform origin with all masses 1
  // (same arithmetic; the principal rotation/inertia are not used by Urho)
  btVector3 center(0, 0, 0);
  if (n) {
    btScalar total = 0;
    for (int i = 0; i < n; i++) {
      center += b->compound->getChildTransform(i).getOrigin() * btScalar(1.0);
      total += btScalar(1.0);
    }
    center /= total;
  }
  while (b->shifted->getNumChildShapes()) b->shifted->removeChildShapeByIndex(b->shifted->getNumChildShapes() - 1);
  for (int i = 0; i < n; i++) {
    btTransform adjusted = b->compound->getChildTransform(i);
    adjusted.setOrigin(adjusted.getOrigin() - center);
    b->shifted->addChildShape(adjusted, b->compound->getChildShape(i));
  }

  bool useCompound = !n || n > 1;
  if (!useCompound) {
    const btTransform& ct = b->shifted->getChildTransform(0);
    btVector3 o = ct.getOrigin();
    btQuaternion q = ct.getRotation();
    if (!(feq(o.x(), 0) && feq(o.y(), 0) && feq(o.z(), 0)) ||
        !(feq(q.w(), 1) && feq(q.x(), 0) && feq(q.y(), 0) && feq(q.z(), 0)))
      useCompound = true;
  }
  btCollisionShape* oldShape = b->body->getCollisionShape();
  b->body->setCollisionShape(useCompound ? (btCollisionShape*)b->shifted : b->shifted->getChildShape(0));
  // single triangle-mesh shape: custom material callback adjusts internal edges (internalEdge_ = true)
  if (!useCompound && b->body->getCollisionShape()->getShapeType() == SCALED_TRIANGLE_MESH_SHAPE_PROXYTYPE)
    b->body->setCollisionFlags(b->body->getCollisionFlags() | btCollisionObject::CF_CUSTOM_MATERIAL_CALLBACK);
  else
    b->body->setCollisionFlags(b->body->getCollisionFlags() & ~btCollisionObject::CF_CUSTOM_MATERIAL_CALLBACK);

  b->com = center;
  bodyApplyTransform(b);

  btVector3 localInertia(0, 0, 0);
  if (b->mass > 0.0f) b->shifted->calculateLocalInertia(b->mass, localInertia);
  b->body->setMassProps(b->mass, localInertia);
  b->body->updateInertiaTensor();

  if (b->inWorld && b->body->getCollisionShape() != oldShape) {
    b->w->dw->removeRigidBody(b->body);
    b->w->dw->addRigidBody(b->body, (short)b->layer, (short)b->mask);
  } else if (b->inWorld) {
    b->w->dw->updateSingleAabb(b->body);
  }
}

API int phys_body_new(int wid, float mass, int layer, int mask, int kinematic) {
  World* w = g_worlds.get(wid);
  if (!w) return 0;
  Body* b = new Body();
  b->w = w;
  b->mass = mass > 0.0f ? mass : 0.0f;
  b->kinematic = kinematic != 0;
  b->layer = layer;
  b->mask = mask;
  b->compound = new btCompoundShape();
  b->shifted = new btCompoundShape();
  b->body = new btRigidBody(b->mass, b, b->shifted, btVector3(0, 0, 0));
  b->simulated = false;  // the constructor queried the motion state; that is not a simulation step
  b->id = g_bodies.add(b);
  b->body->setUserIndex(b->id);
  bodyUpdateMass(b);
  bodyAddToWorld(b);
  return b->id;
}

static void bodyDetachChildren(Body* b) {
  while (b->compound->getNumChildShapes()) b->compound->removeChildShapeByIndex(b->compound->getNumChildShapes() - 1);
  while (b->shifted->getNumChildShapes()) b->shifted->removeChildShapeByIndex(b->shifted->getNumChildShapes() - 1);
}

// call only once nothing references the shapes any more (body re-added / removed)
static void bodyDeleteChildren(Body* b) {
  for (int i = 0; i < b->children.size(); i++) {
    delete b->children[i].shape;
    if (b->children[i].mesh) meshRelease(b->children[i].mesh);
  }
  b->children.clear();
}

static void bodyDelete(Body* b) {
  bodyRemoveFromWorld(b);
  b->body->setCollisionShape(b->shifted);
  bodyDetachChildren(b);
  bodyDeleteChildren(b);
  delete b->body;
  delete b->shifted;
  delete b->compound;
  g_bodies.drop(b->id);
  delete b;
}

API void phys_body_free(int bid) {
  Body* b = g_bodies.get(bid);
  if (b) bodyDelete(b);
}

API void phys_body_set_transform(int bid, float px, float py, float pz, float qx, float qy, float qz, float qw) {
  Body* b = g_bodies.get(bid);
  if (!b) return;
  b->pos.setValue(px, py, pz);
  b->rot.setValue(qx, qy, qz, qw);
  bodyApplyTransform(b);
}

// node transform (for dynamic bodies this is what Bullet last synchronized)
API int phys_body_get_transform(int bid) {
  Body* b = g_bodies.get(bid);
  if (!b) return 0;
  g_scratch[0] = b->pos.x(); g_scratch[1] = b->pos.y(); g_scratch[2] = b->pos.z();
  g_scratch[3] = b->rot.x(); g_scratch[4] = b->rot.y(); g_scratch[5] = b->rot.z(); g_scratch[6] = b->rot.w();
  return 1;
}

API void phys_body_set_layer_mask(int bid, int layer, int mask) {
  Body* b = g_bodies.get(bid);
  if (!b) return;
  b->layer = layer;
  b->mask = mask;
  bodyRemoveFromWorld(b);
  bodyAddToWorld(b);
}

API void phys_body_set_factors(int bid, float lx, float ly, float lz, float ax, float ay, float az) {
  Body* b = g_bodies.get(bid);
  if (!b) return;
  b->body->setLinearFactor(btVector3(lx, ly, lz));  // also rescales the inverse mass (Bullet)
  b->body->setAngularFactor(btVector3(ax, ay, az));
}

API void phys_body_clear_shapes(int bid) {
  Body* b = g_bodies.get(bid);
  if (!b) return;
  // as Urho CollisionShape::ReleaseShape: detach, update the body (re-added if its shape pointer
  // changed, which drops cached pair algorithms), then delete the shapes
  bodyDetachChildren(b);
  bodyUpdateMass(b);
  bodyDeleteChildren(b);
}

static int bodyAddShape(int bid, btCollisionShape* shape, int mesh, float px, float py, float pz, float qx, float qy,
                        float qz, float qw) {
  Body* b = g_bodies.get(bid);
  if (!b) {
    delete shape;
    return 0;
  }
  Child c = {shape, mesh};
  b->children.push_back(c);
  b->compound->addChildShape(btTransform(btQuaternion(qx, qy, qz, qw), btVector3(px, py, pz)), shape);
  bodyUpdateMass(b);
  return 1;
}

// sx..sz = full extents (already including the node world scale)
API int phys_body_add_box(int bid, float sx, float sy, float sz, float px, float py, float pz, float qx, float qy,
                          float qz, float qw, float margin) {
  if (!g_bodies.get(bid)) return 0;
  btBoxShape* s = new btBoxShape(btVector3(sx * 0.5f, sy * 0.5f, sz * 0.5f));
  s->setMargin(margin);
  return bodyAddShape(bid, s, 0, px, py, pz, qx, qy, qz, qw);
}

API int phys_body_add_sphere(int bid, float radius, float px, float py, float pz, float qx, float qy, float qz, float qw) {
  if (!g_bodies.get(bid)) return 0;
  btSphereShape* s = new btSphereShape(radius);
  s->setMargin(DEFAULT_MARGIN);  // as Urho; a sphere's effective margin is its radius
  return bodyAddShape(bid, s, 0, px, py, pz, qx, qy, qz, qw);
}

API int phys_body_add_capsule(int bid, float radius, float cylinderHeight, float px, float py, float pz, float qx,
                              float qy, float qz, float qw) {
  if (!g_bodies.get(bid)) return 0;
  btCapsuleShape* s = new btCapsuleShape(radius, cylinderHeight);
  s->setMargin(DEFAULT_MARGIN);  // ignored by btCapsuleShape (margin == radius), kept for parity with Urho
  return bodyAddShape(bid, s, 0, px, py, pz, qx, qy, qz, qw);
}

API int phys_body_add_cylinder(int bid, float radius, float height, float px, float py, float pz, float qx, float qy,
                               float qz, float qw, float margin) {
  if (!g_bodies.get(bid)) return 0;
  btCylinderShape* s = new btCylinderShape(btVector3(radius, height * 0.5f, radius));
  s->setMargin(margin);
  return bodyAddShape(bid, s, 0, px, py, pz, qx, qy, qz, qw);
}

// margin: Urho sets CollisionShape::margin_ (default 0.04) on the btScaledBvhTriangleMeshShape too; it is
// the triangle margin used by convex-vs-mesh contacts and sweeps (KCC).
API int phys_body_add_trimesh(int bid, int mid, float sx, float sy, float sz, float px, float py, float pz, float qx,
                              float qy, float qz, float qw, float margin) {
  Mesh* m = g_meshes.get(mid);
  if (!g_bodies.get(bid) || !m || m->freed || !m->shape) return 0;
  btScaledBvhTriangleMeshShape* s = new btScaledBvhTriangleMeshShape(m->shape, btVector3(sx, sy, sz));
  s->setMargin(margin);
  m->refs++;
  return bodyAddShape(bid, s, mid, px, py, pz, qx, qy, qz, qw);
}

// ---- kinematic character controller (rbfx / Lumak KinematicCharacterController) -----------
static void kccApply(Kcc* k, const btVector3& gravity, float stepHeight, float maxJumpHeight, float jumpSpeed,
                     float fallSpeed, float maxSlopeDeg, float linearDamping, float angularDamping) {
  btKinematicCharacterController* c = k->ctl;  // ApplySettings order
  c->setGravity(gravity);
  c->setLinearDamping(linearDamping);
  c->setAngularDamping(angularDamping);
  c->setStepHeight(stepHeight);
  c->setMaxJumpHeight(maxJumpHeight);
  c->setMaxSlope(DEG2RAD * maxSlopeDeg);
  c->setJumpSpeed(jumpSpeed);
  c->setFallSpeed(fallSpeed);
}

API int phys_kcc_new(int wid, float radius, float cylinderHeight, float ox, float oy, float oz, int layer, int mask) {
  World* w = g_worlds.get(wid);
  if (!w) return 0;
  Kcc* k = new Kcc();
  k->w = w;
  k->offset.setValue(ox, oy, oz);
  k->layer = layer;
  k->mask = mask;
  k->shape = new btCapsuleShape(radius, cylinderHeight);
  k->ghost = new btPairCachingGhostObject();
  k->ghost->setCollisionFlags(btCollisionObject::CF_CHARACTER_OBJECT);
  k->ghost->setCollisionShape(k->shape);
  btTransform start;
  start.setIdentity();
  start.setOrigin(k->offset);
  k->ghost->setWorldTransform(start);
  // 2.86.1's constructor calls setUp() before initialising m_gravity: construct in zeroed memory so
  // that read is deterministic (0 -> plain setUpVector).
  void* mem = btAlignedAlloc(sizeof(btKinematicCharacterController), 16);
  memset(mem, 0, sizeof(btKinematicCharacterController));
  k->ctl = new (mem) btKinematicCharacterController(k->ghost, k->shape, 0.4f, btVector3(0, 1, 0));
  // rbfx defaults: gravity (0,-14,0), step 0.4, max jump 2, jump 6, fall 55, slope 45, damping 0.2/0.2
  kccApply(k, btVector3(0, -14.0f, 0), 0.4f, 2.0f, 6.0f, 55.0f, 45.0f, 0.2f, 0.2f);
  // setUp() rotated the ghost from the default Z-up to Y-up; rbfx re-applies the node transform
  // (SetTransform) after creating the controller -> upright capsule, identity rotation.
  k->ghost->setWorldTransform(start);
  w->dw->addCollisionObject(k->ghost, layer, mask);
  w->dw->addAction(k->ctl);
  w->numKcc++;
  return g_kccs.add(k);
}

static void kccDelete(int kid, Kcc* k) {
  k->w->dw->removeAction(k->ctl);
  k->w->dw->removeCollisionObject(k->ghost);
  k->w->numKcc--;
  k->ctl->~btKinematicCharacterController();
  btAlignedFree(k->ctl);
  delete k->ghost;
  delete k->shape;
  delete k;
  g_kccs.drop(kid);
}

API void phys_kcc_free(int kid) {
  Kcc* k = g_kccs.get(kid);
  if (k) kccDelete(kid, k);
}

API void phys_kcc_set_params(int kid, float gx, float gy, float gz, float stepHeight, float maxJumpHeight,
                             float jumpSpeed, float fallSpeed, float maxSlopeDeg, float linearDamping,
                             float angularDamping) {
  Kcc* k = g_kccs.get(kid);
  if (k) kccApply(k, btVector3(gx, gy, gz), stepHeight, maxJumpHeight, jumpSpeed, fallSpeed, maxSlopeDeg,
                  linearDamping, angularDamping);
}

API void phys_kcc_set_layer_mask(int kid, int layer, int mask) {
  Kcc* k = g_kccs.get(kid);
  if (!k) return;
  k->layer = layer;
  k->mask = mask;
  k->w->dw->removeCollisionObject(k->ghost);
  k->w->dw->addCollisionObject(k->ghost, layer, mask);
}

API void phys_kcc_set_walk(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->setWalkDirection(btVector3(x, y, z));
}

API void phys_kcc_jump(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->jump(btVector3(x, y, z));
}

API void phys_kcc_apply_impulse(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->applyImpulse(btVector3(x, y, z));
}

API int phys_kcc_on_ground(int kid) {
  Kcc* k = g_kccs.get(kid);
  return k ? (k->ctl->onGround() ? 1 : 0) : -1;
}

API int phys_kcc_can_jump(int kid) {
  Kcc* k = g_kccs.get(kid);
  return k ? (k->ctl->canJump() ? 1 : 0) : -1;
}

API void phys_kcc_set_linear_velocity(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->setLinearVelocity(btVector3(x, y, z));
}

static int out3(const btVector3& v) {
  g_scratch[0] = v.x();
  g_scratch[1] = v.y();
  g_scratch[2] = v.z();
  return 1;
}

API int phys_kcc_get_linear_velocity(int kid) {
  Kcc* k = g_kccs.get(kid);
  return k ? out3(k->ctl->getLinearVelocity()) : 0;
}

API void phys_kcc_set_angular_velocity(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->setAngularVelocity(btVector3(x, y, z));
}

API int phys_kcc_get_angular_velocity(int kid) {
  Kcc* k = g_kccs.get(kid);
  return k ? out3(k->ctl->getAngularVelocity()) : 0;
}

API void phys_kcc_warp(int kid, float x, float y, float z) {
  Kcc* k = g_kccs.get(kid);
  if (k) k->ctl->warp(btVector3(x, y, z) + k->offset);
}

API int phys_kcc_get_position(int kid) {
  Kcc* k = g_kccs.get(kid);
  return k ? out3(k->ghost->getWorldTransform().getOrigin() - k->offset) : 0;
}

// ---- ray casts (Urho PhysicsWorld::RaycastSingle / Raycast) -------------------------------
// Only rigid bodies are reported (Urho returns RigidBody user pointers): ghosts are filtered out in
// needsCollision so they neither show up nor block.
static inline bool isRigid(btBroadphaseProxy* p) {
  return ((const btCollisionObject*)p->m_clientObject)->getInternalType() == btCollisionObject::CO_RIGID_BODY;
}
struct ClosestRigidRay : public btCollisionWorld::ClosestRayResultCallback {
  ClosestRigidRay(const btVector3& a, const btVector3& b) : ClosestRayResultCallback(a, b) {}
  bool needsCollision(btBroadphaseProxy* p) const override { return ClosestRayResultCallback::needsCollision(p) && isRigid(p); }
};
struct AllRigidRay : public btCollisionWorld::AllHitsRayResultCallback {
  AllRigidRay(const btVector3& a, const btVector3& b) : AllHitsRayResultCallback(a, b) {}
  bool needsCollision(btBroadphaseProxy* p) const override { return AllHitsRayResultCallback::needsCollision(p) && isRigid(p); }
};

// Urho Ray(origin, direction) normalizes the direction (Vector3::Normalized)
static inline btVector3 rayDir(float dx, float dy, float dz) {
  btVector3 d(dx, dy, dz);
  float l2 = dx * dx + dy * dy + dz * dz;
  if (!feq(l2, 1.0f) && l2 > 0.0f) d *= 1.0f / sqrtf(l2);
  return d;
}

API int phys_raycast_single(int wid, float ox, float oy, float oz, float dx, float dy, float dz, float maxDistance,
                            int mask) {
  World* w = g_worlds.get(wid);
  if (!w) return 0;
  btVector3 from(ox, oy, oz);
  btVector3 to = from + maxDistance * rayDir(dx, dy, dz);
  ClosestRigidRay cb(from, to);
  cb.m_collisionFilterGroup = (short)0xffff;
  cb.m_collisionFilterMask = (short)mask;
  w->dw->rayTest(cb.m_rayFromWorld, cb.m_rayToWorld, cb);
  if (!cb.hasHit()) return 0;
  const btVector3& p = cb.m_hitPointWorld;
  const btVector3& nn = cb.m_hitNormalWorld;
  g_scratch[0] = p.x(); g_scratch[1] = p.y(); g_scratch[2] = p.z();
  g_scratch[3] = nn.x(); g_scratch[4] = nn.y(); g_scratch[5] = nn.z();
  g_scratch[6] = (p - from).length();
  g_scratch[7] = cb.m_closestHitFraction;
  return cb.m_collisionObject->getUserIndex();
}

// returns the number of hits (all of them, sorted by distance) stored at phys_hits_ptr()
API int phys_raycast_all(int wid, float ox, float oy, float oz, float dx, float dy, float dz, float maxDistance, int mask) {
  g_hits.resize(0);
  World* w = g_worlds.get(wid);
  if (!w) return 0;
  btVector3 from(ox, oy, oz);
  btVector3 to = from + maxDistance * rayDir(dx, dy, dz);
  AllRigidRay cb(from, to);
  cb.m_collisionFilterGroup = (short)0xffff;
  cb.m_collisionFilterMask = (short)mask;
  w->dw->rayTest(cb.m_rayFromWorld, cb.m_rayToWorld, cb);
  int n = cb.m_collisionObjects.size();
  for (int i = 0; i < n; i++) {
    const btVector3& p = cb.m_hitPointWorld[i];
    const btVector3& nn = cb.m_hitNormalWorld[i];
    Hit h = {cb.m_collisionObjects[i]->getUserIndex(), p.x(), p.y(), p.z(), nn.x(), nn.y(), nn.z(),
             (p - from).length(), cb.m_hitFractions[i]};
    // insertion sort by distance (stable; hit counts are small)
    g_hits.push_back(h);
    int j = g_hits.size() - 1;
    while (j > 0 && g_hits[j - 1].distance > h.distance) {
      g_hits[j] = g_hits[j - 1];
      j--;
    }
    g_hits[j] = h;
  }
  return n;
}

// ---- teardown -------------------------------------------------------------------------
API void phys_world_free(int wid) {
  World* w = g_worlds.get(wid);
  if (!w) return;
  for (int i = 1; i < g_kccs.v.size(); i++)
    if (g_kccs.v[i] && g_kccs.v[i]->w == w) kccDelete(i, g_kccs.v[i]);
  for (int i = 1; i < g_bodies.v.size(); i++)
    if (g_bodies.v[i] && g_bodies.v[i]->w == w) bodyDelete(g_bodies.v[i]);
  delete w->dw;
  delete w->solver;
  delete w->broadphase;
  delete w->ghostCb;
  delete w->dispatcher;
  delete w->cfg;
  delete w;
  g_worlds.drop(wid);
}
