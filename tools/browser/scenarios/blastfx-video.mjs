// 榴弹器特效演示录屏（真实点按操作按钮）：
//   node tools/browser/run.mjs tools/browser/scenarios/blastfx-video.mjs --dir .cache/blastfx/web-mobile --gpu --size 844x390@2 --out .cache/blastfx/video
// 输出 <out>/blastfx-demo.mp4：画面按 CDP 帧时间戳还原成真实速度（30 fps）；声音按游戏里实际触发发射 / 爆炸音效的时刻
// （轮询 Lua 记录，误差约 ±40 ms）把 runtime/shared/assets/audio 的两段音效混进去，并垫一层原版田间环境音。
import { mkdir, writeFile, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { execFileSync } from 'node:child_process'

const SETUP = `
function __demoSetup()
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true;g.profile.data.lastMode='boom'
  local d=D.afterTutorial('boom')
  d.s.owned.fork=true;d.s.owned.vacuum=true;d.s.owned.launcher=true;d.s.tool='launcher'
  d.s.levels.launcher_burst=1;d.s.levels.launcher_radius=2;d.s.levels.launcher_rate=2
  d.s.settings.hints='off'
  g:installDomain(d,'new');g.started=true;g.paused=false;g.views:open('hud')
  g.player:warp(0,3);g.player.yaw=0;g.player.pitch=20
  local fx=g.world.blastFX;__events={}
  local play=fx.play
  fx.play=function(self,name,...) __events[#__events+1]=name;return play(self,name,...) end
  return true
end
function __drain()
  local ok,R=pcall(require,'shim.records.records');if ok and R then R.toasts={} end
  local v=CarrotGame.views;if v.toastText and v.toastText:find('称号') then v.toastTime=0 end
  local out=table.concat(__events or {},',');__events={}
  return out
end`

export default async function (t) {
  const out = t.outDir
  const s = expr => t.luaValue(`return ${expr}`)
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1500)
  await t.lua(SETUP)
  await s('__demoSetup()')
  await t.wait(1800)
  await s('__drain()')

  const cdp = await t.page.createCDPSession()
  const frames = []
  cdp.on('Page.screencastFrame', async f => {
    frames.push({ data: f.data, ts: f.metadata.timestamp })
    try { await cdp.send('Page.screencastFrameAck', { sessionId: f.sessionId }) } catch {}
  })
  const events = []
  let polling = true
  const t0 = Date.now()
  const poll = (async () => {
    while (polling) {
      const got = String(await s('__drain()') || '')
      const now = Date.now()
      for (const name of got.split(',').filter(Boolean)) events.push({ name, at: now })
      await t.wait(35)
    }
  })()
  await cdp.send('Page.startScreencast', { format: 'jpeg', quality: 88, everyNthFrame: 1 })
  const start = Date.now()
  await t.wait(700)
  const yaws = [0, 16, -14]
  for (let i = 0; i < 3; i++) {
    await s(`(function() CarrotGame.player.yaw=${yaws[i]} end)() or true`)
    await t.wait(250)
    await t.tapId('harvest_face', 80)
    await t.wait(1750)                              // 2 级发射频率：充能 1.43 秒，留出看充满闪光
  }
  // 满级：4 连发、爆炸半径 3.3 米
  await s(`(function() local d=CarrotGame.d;d.s.levels.launcher_burst=4;d.s.levels.launcher_radius=4;CarrotGame.player.yaw=4 end)() or true`)
  await t.wait(300)
  await t.tapId('harvest_face', 80)
  await t.wait(2800)
  await cdp.send('Page.stopScreencast')
  polling = false
  await poll
  const end = Date.now()
  console.log(`frames ${frames.length}, events ${events.map(e => e.name).join(' ')}, ${((end - start) / 1000).toFixed(1)} s`)

  // ---- 帧 → 真实速度视频
  const dir = join(out, 'frames')
  await rm(dir, { recursive: true, force: true }); await mkdir(dir, { recursive: true })
  const lines = []
  for (let i = 0; i < frames.length; i++) {
    const name = `f${String(i).padStart(5, '0')}.jpg`
    await writeFile(join(dir, name), Buffer.from(frames[i].data, 'base64'))
    const next = i + 1 < frames.length ? frames[i + 1].ts : frames[i].ts + 1 / 30
    lines.push(`file '${name}'`, `duration ${Math.max(0.001, next - frames[i].ts).toFixed(4)}`)
  }
  lines.push(`file 'f${String(frames.length - 1).padStart(5, '0')}.jpg'`)
  await writeFile(join(dir, 'list.txt'), lines.join('\n'))
  const silent = join(out, 'blastfx-silent.mp4')
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', join(dir, 'list.txt'),
    '-vf', 'fps=30,scale=trunc(iw/2)*2:trunc(ih/2)*2', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '20', silent])

  // ---- 音效：按触发时刻（相对第一帧）混音
  const firstFrameMs = frames[0].ts * 1000          // CDP 帧时间戳是墙钟秒（epoch），与 Date.now 同源
  const audio = { boom: 'runtime/shared/assets/audio/blast_boom.wav', launch: 'runtime/shared/assets/audio/blast_launch.wav' }
  const gain = { boom: 0.62, launch: 0.42 }
  const args = ['-loglevel', 'error', '-y', '-i', silent, '-stream_loop', '-1', '-i', '../TapTap/原版/assets/audio/farm_loop.wav']
  const filters = ['[1:a]volume=0.22[bg]']
  const mixes = ['[bg]']
  events.forEach((e, i) => {
    args.push('-i', audio[e.name])
    const delay = Math.max(0, Math.round(e.at - firstFrameMs))
    filters.push(`[${i + 2}:a]adelay=${delay}|${delay},volume=${gain[e.name]}[e${i}]`)
    mixes.push(`[e${i}]`)
  })
  filters.push(`${mixes.join('')}amix=inputs=${mixes.length}:normalize=0:duration=first[aout]`)
  const final = join(out, 'blastfx-demo.mp4')
  execFileSync('ffmpeg', [...args, '-filter_complex', filters.join(';'), '-map', '0:v', '-map', '[aout]', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '128k', '-shortest', final])
  console.log('video', final, 'first frame offset', ((firstFrameMs - t0) / 1000).toFixed(2))
}
