// 由 tools/browser/acceptance.mjs 调用：打开测试包，等原版验收脚本跑完。
// 结束条件：出现 *ALL_PASS* 等总标记；或 25 秒（有报错后 12 秒）没有新输出；总上限 150 秒。报错不立即停，继续收集后续输出。
export default async function (t) {
  const name = process.env.ACC_NAME || '?'
  await t.open()
  const t0 = Date.now()
  let seen = 0, lastNew = Date.now(), verdict = '', errors = 0
  // 各脚本的最终标记（脚本会 require 别的验收脚本，所以不能见到任意 *_ALL_PASS 就停）；没有的靠空闲超时结束
  const DONE = {
    dbg_acceptance: /ACCEPTANCE_ALL_PASS/, mobile_acceptance: /MOBILE_ALL_PASS/, interaction_acceptance: /INTERACTION_ALL_PASS/,
    harvest_feel_acceptance: /HARVEST_FEEL_ALL_PASS/, supplies_acceptance: /SUPPLY_ALL_PASS/, supplies_rules: /SUPPLIES_RULES_PASS/,
    progression_acceptance: /PROGRESSION_ALL_PASS/, classic_rewards_acceptance: /CLASSIC_REWARDS_ALL_PASS/,
    coin_rewards_acceptance: /COIN_REWARDS_ALL_PASS/, tutorial_rewards_acceptance: /TUTORIAL_REWARDS_MIGRATION_AND_CLAIM_PASS/,
    v_player_feedback_acceptance: /PLAYER_FEEDBACK_ACCEPTANCE_PASS/, tutorial_acceptance: /TUTORIAL_ALL_PASS/,
  }
  const done = DONE[name] || /V_FINISH/
  while (!verdict) {
    await t.wait(500)
    const lua = t.logs.filter(l => /^\[(log|error|warn)\]/.test(l))
    for (const l of lua.slice(seen)) {
      if (/PASS|FAIL|DBG|FINISH|COMPLETE|assert|\[lua\]|traceback|ERROR/i.test(l) && !/GL Driver|WebGL|favicon|navigator.vibrate/.test(l)) console.log(l.slice(0, 400))
      if (/PASS|DBG|COMPLETE/.test(l)) lastNew = Date.now()
      if (done.test(l)) verdict = errors ? 'ERROR' : 'PASS'
      if ((/^\[error\]/.test(l) && !/favicon|Failed to load resource|navigator.vibrate/.test(l)) || /V_ERROR/.test(l)) { errors++; lastNew = Date.now() }
    }
    seen = lua.length
    if (!verdict && Date.now() - lastNew > (errors ? 12000 : 25000)) verdict = errors ? 'ERROR' : 'IDLE'
    if (!verdict && Date.now() - t0 > 150000) verdict = 'TIMEOUT'
  }
  await t.shot(`acc-${name}`)
  console.log(`VERDICT ${verdict} ${name}`)
}
