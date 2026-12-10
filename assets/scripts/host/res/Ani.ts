// Urho3D animation (.ani, "UANI") parser — Animation::BeginLoad. Output in **Urho space**.
// No .ani file is in use by the game (the keeper is posed manually from Lua), but the
// format is tiny, so it is supported for completeness. No `cc` import.
//
//   "UANI" cstring name, f32 length, u32 numTracks; per track:
//     cstring boneName, u8 channelMask (1 position, 2 rotation, 4 scale), u32 numKeyFrames;
//     per key: f32 time, [vec3 position], [quat rotation (w,x,y,z)], [vec3 scale]
// Triggers live in an optional sidecar "<name>.xml"/".json" (text asset), not in the .ani.

import { Reader, MdlError } from './MdlFormat';
import type { Vec3, Quat } from './MdlFormat';

export const AnimChannel = { POSITION: 1, ROTATION: 2, SCALE: 4 } as const;

export interface AniKeyFrame { time: number; position?: Vec3; rotation?: Quat; scale?: Vec3 }
export interface AniTrack { name: string; channelMask: number; keyFrames: AniKeyFrame[] }
export interface AniAnimation { name: string; length: number; tracks: AniTrack[] }

export function parseAni(src: ArrayBuffer | ArrayBufferView): AniAnimation {
  const r = new Reader(src);
  const id = r.id();
  if (id !== 'UANI') throw new MdlError(`not an Urho animation (id "${id}")`);
  const name = r.cstring();
  const length = r.f32();
  const tracks: AniTrack[] = [];
  const numTracks = r.u32();
  for (let t = 0; t < numTracks; t++) {
    const trackName = r.cstring();
    const channelMask = r.u8();
    const n = r.u32();
    const keyFrames: AniKeyFrame[] = [];
    for (let k = 0; k < n; k++) {
      const key: AniKeyFrame = { time: r.f32() };
      if (channelMask & AnimChannel.POSITION) key.position = r.vec3();
      if (channelMask & AnimChannel.ROTATION) { const w = r.f32(), x = r.f32(), y = r.f32(), z = r.f32(); key.rotation = { w, x, y, z }; }
      if (channelMask & AnimChannel.SCALE) key.scale = r.vec3();
      keyFrames.push(key);
    }
    tracks.push({ name: trackName, channelMask, keyFrames });
  }
  return { name, length, tracks };
}
