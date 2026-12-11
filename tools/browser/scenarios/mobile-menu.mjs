// 手机横屏主页截图（2026-12-11，用户反馈：移动端主页按钮太大、页面显示不全）。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/mobile-menu.mjs --dir .cache/web-preview-mobilefix --size 667x375@2 --out .cache/browser/menu-667
// 截：新玩家主页（教程前）、经典主页（教程完成 + 无尽进行中，最满的一版），并打印主页面板是否超出可视区。
export default async function (t) {
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const fit = async name => {
    const [vals] = await lua(`local UI=require('urhox-libs/UI');local HUD=require('Game/MobileHUD');local a=HUD.viewport(true)
      local root=CarrotGame.views.root;local worst=0;local count=0;local who=''
      local rl=root:GetAbsoluteLayout();local f=(UI.GetHeight()/require('Game/FarmUI').unit())/rl.h -- 布局单位 → CSS 像素
      local function walk(w)
        if not w then return end
        local l=w.GetAbsoluteLayout and w:GetAbsoluteLayout() or nil
        if l and w.props and w.props.id then
          local bottom=(l.y+l.h)*f;local right=(l.x+l.w)*f
          local o=math.max(bottom-(a.y+a.h),right-(a.x+a.w));if o>worst then worst=o;who=w.props.id end;count=count+1
        end
        for _,c in ipairs(w.children or {}) do walk(c) end
      end
      walk(root)
      return string.format('area %dx%d @(%d,%d) ids=%d overflow=%.1f %s',math.floor(a.w),math.floor(a.h),math.floor(a.x),math.floor(a.y),count,worst,who)`)
    console.log(name, vals)
  }
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.wait(1200); await t.shot('menu-new'); await fit('menu-new')
  await lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true
    local d=D.afterTutorial('classic');d.s.coins=1860
    g:installDomain(d,'new');g.views:open('main')`)
  await lua(`local F=require('Game/EndlessFlow');local g=CarrotGame;F.enter(g,true);g.views:open('main')`)
  await t.wait(1000); await t.shot('menu-full'); await fit('menu-full')
}
