// 百度统计引导脚本（做法同农场超市 / 包塘 233 版）：写进 index.html 的 <head>，在引擎下载之前执行，
// 这样“页面打开了但游戏没起来”的情况也能看到。每种生命周期事件每次打开只报一次：
//   lifecycle / document_start       页面开始加载
//   lifecycle / script_load_error    有脚本加载失败（不报地址）
//   lifecycle / runtime_error        JS 报错（不报内容）
//   lifecycle / unhandled_rejection  Promise 未处理的失败（不报内容）
// 然后异步加载 hm.js；游戏里的事件见 assets/scripts/platform/Analytics.ts。
export function baiduBootstrap(siteId) {
  if (!/^[a-f0-9]{32}$/i.test(siteId)) throw new Error('BAIDU_TONGJI_ID 应为 32 位统计代码 ID（hm.js? 后面那串）')
  return `var _hmt=_hmt||[];(function(){
var sent={};
function report(action,label){try{if(sent[action])return;sent[action]=true;_hmt.push(['_trackEvent','lifecycle',action,label]);}catch(e){}}
report('document_start','web-mobile');
window.addEventListener('error',function(e){var target=e.target;if(target&&target!==window){var tag=String(target.tagName||'').toLowerCase();if(tag==='script')report('script_load_error','script');}else{report('runtime_error','javascript');}},true);
window.addEventListener('unhandledrejection',function(){report('unhandled_rejection','promise');});
var hm=document.createElement('script');hm.src='https://hm.baidu.com/hm.js?${siteId}';hm.async=true;
var s=document.getElementsByTagName('script')[0];if(s&&s.parentNode){s.parentNode.insertBefore(hm,s);}else{document.head.appendChild(hm);}
})();`
}
