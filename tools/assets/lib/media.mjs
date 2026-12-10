// Image (ImageMagick → WebP) and audio (ffmpeg → mp3) encoders. Deterministic for fixed tool versions.
import { run } from './util.mjs'
import { readFile, rm } from 'node:fs/promises'

export async function toolVersions() {
  const v = async (cmd, args) => (await run(cmd, args, { allowFail: true }).catch(() => ({ stdout: Buffer.from('missing') }))).stdout.toString().split('\n')[0].trim()
  return {
    magick: await v('magick', ['-version']),
    ffmpeg: await v('ffmpeg', ['-version']),
  }
}

// ---- images ---------------------------------------------------------------

/** { width, height, hasAlpha } — hasAlpha only when an alpha channel exists AND some pixel is not opaque. */
export async function probeImage(file) {
  const { stdout } = await run('magick', ['identify', '-format', '%w %h %[channels] %[opaque]\n', file + '[0]'])
  const m = /^(\d+) (\d+) (\S+)(?:\s+[\d.]+)?\s+(True|False)/.exec(stdout.toString().trim())
  if (!m) throw new Error(`cannot probe image ${file}: ${stdout}`)
  return { width: +m[1], height: +m[2], channels: m[3], hasAlpha: /a/.test(m[3]) && m[4] === 'False' }
}

const pow2 = n => 2 ** Math.round(Math.log2(n))
const floorPow2 = n => 2 ** Math.floor(Math.log2(n))

/** Target size for a policy: cap the max dimension (keep aspect), optional power-of-two rounding. Never upscales except POT rounding. */
export function targetSize(w, h, policy) {
  const scale = Math.min(1, policy.maxSize / Math.max(w, h))
  let tw = Math.max(1, Math.round(w * scale)), th = Math.max(1, Math.round(h * scale))
  if (policy.pot) {
    const r = policy.pot === 'floor' ? floorPow2 : pow2
    tw = Math.min(r(tw), floorPow2(policy.maxSize))
    th = Math.min(r(th), floorPow2(policy.maxSize))
  }
  return [tw, th]
}

/** Encode to WebP; returns the output bytes. */
export async function encodeWebp(src, tmpOut, info, policy) {
  const [tw, th] = targetSize(info.width, info.height, policy)
  const args = [src + '[0]', '-strip']
  if (!info.hasAlpha) args.push('-alpha', 'off')
  if (tw !== info.width || th !== info.height) args.push('-resize', `${tw}x${th}!`)
  args.push('-define', 'webp:method=6')
  if (policy.lossless) args.push('-define', 'webp:lossless=true', '-quality', '100')
  else {
    args.push('-quality', String(policy.quality))
    if (info.hasAlpha) args.push('-define', `webp:alpha-quality=${policy.alphaQuality}`)
  }
  args.push('webp:' + tmpOut)
  await run('magick', args)
  const bytes = await readFile(tmpOut)
  await rm(tmpOut, { force: true })
  return { bytes, width: tw, height: th }
}

// ---- audio ----------------------------------------------------------------

/** { sampleRate, channels, samples, duration } of the first audio stream. */
export async function probeAudio(file) {
  const { stdout } = await run('ffprobe', ['-v', 'error', '-select_streams', 'a:0', '-show_entries', 'stream=sample_rate,channels,duration_ts,duration', '-of', 'json', file])
  const s = JSON.parse(stdout.toString()).streams[0]
  const sampleRate = +s.sample_rate
  const samples = s.duration_ts !== undefined ? +s.duration_ts : Math.round(+s.duration * sampleRate)
  return { sampleRate, channels: +s.channels, samples, duration: samples / sampleRate }
}

/** LAME/Info tag: encoder delay and padding (samples), if present. */
export function lameGapless(mp3) {
  const i = mp3.indexOf('Info') >= 0 ? mp3.indexOf('Info') : mp3.indexOf('Xing')
  if (i < 0 || i > 64) return null
  const flags = mp3.readUInt32BE(i + 4)
  let p = i + 8
  if (flags & 1) p += 4 // frames
  if (flags & 2) p += 4 // bytes
  if (flags & 4) p += 100 // TOC
  if (flags & 8) p += 4 // quality
  // LAME extension: 9-byte encoder string, then 12 bytes, then delay/padding (3 bytes)
  const q = p + 21
  if (q + 3 > mp3.length) return null
  const frames = flags & 1 ? mp3.readUInt32BE(i + 8) : 0
  return { delay: (mp3[q] << 4) | (mp3[q + 1] >> 4), padding: ((mp3[q + 1] & 0x0f) << 8) | mp3[q + 2], frames }
}

export async function encodeMp3(src, tmpOut, policy) {
  await run('ffmpeg', ['-nostdin', '-v', 'error', '-y', '-i', src, '-map_metadata', '-1', '-ac', String(policy.channels), '-ar', String(policy.sampleRate),
    '-c:a', 'libmp3lame', '-b:a', policy.bitrate, '-id3v2_version', '0', '-write_xing', '1', '-f', 'mp3', tmpOut])
  const bytes = await readFile(tmpOut)
  await rm(tmpOut, { force: true })
  return bytes
}
