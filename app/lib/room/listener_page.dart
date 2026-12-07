// Student listener page served by the presenter device. Plain HTML/JS so it
// runs in any phone browser (Android, HarmonyOS, iOS) with nothing to install.
String listenerHtml(String code) => '''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#111418">
<title>课堂同传 · $code</title>
<style>
:root{--bg:#f6f7f9;--fg:#15181c;--muted:#6b7280;--card:#fff;--acc:#2563eb;--fs:20px}
body.dark{--bg:#111418;--fg:#e8eaed;--muted:#9aa0a6;--card:#1b1f24;--acc:#7aa2ff}
*{box-sizing:border-box}html,body{margin:0;height:100%;background:var(--bg);color:var(--fg);
font-family:-apple-system,"PingFang SC","HarmonyOS Sans SC","Microsoft YaHei",system-ui,sans-serif}
header{position:sticky;top:0;display:flex;gap:8px;align-items:center;padding:10px 12px;
background:var(--bg);border-bottom:1px solid rgba(127,127,127,.2);z-index:2;flex-wrap:wrap}
header b{margin-right:auto;font-size:15px}
.dot{width:8px;height:8px;border-radius:50%;background:#ef4444;display:inline-block;margin-right:6px}
.dot.on{background:#22c55e}
button,select{font:inherit;font-size:14px;padding:6px 10px;border-radius:8px;border:1px solid rgba(127,127,127,.35);
background:var(--card);color:var(--fg)}
button.on{background:var(--acc);color:#fff;border-color:var(--acc)}
main{padding:12px 12px 40vh}
.seg{background:var(--card);border-radius:12px;padding:12px 14px;margin:0 0 10px;font-size:var(--fs);line-height:1.5}
.src{color:var(--muted);font-size:.8em}.tgt{font-weight:600}
.seg.live .src::after{content:" ▍";color:var(--acc);animation:b 1s steps(1) infinite}
.seg.live .tgt{opacity:.75}
@keyframes b{50%{opacity:0}}
body.m-src .tgt,body.m-tgt .src{display:none}
body.m-src .src,body.m-tgt .tgt{font-size:1em;color:var(--fg);font-weight:600}
#empty{color:var(--muted);text-align:center;margin-top:30vh}
</style></head><body class="dark">
<header>
 <b><span id="dot" class="dot"></span>课堂同传 $code</b>
 <select id="mode"><option value="both">双语</option><option value="tgt">只看译文</option><option value="src">只看原文</option></select>
 <button id="minus">A-</button><button id="plus">A+</button>
 <button id="speak">🔈 朗读译文</button><button id="theme">🌓</button>
</header>
<main id="list"><div id="empty">等待讲者开始…</div></main>
<script>
const list=document.getElementById('list'),dot=document.getElementById('dot');
const segs=new Map();let fs=+(localStorage.fs||20),speak=false,follow=true;
const body=document.body;
function setFs(v){fs=Math.max(14,Math.min(44,v));localStorage.fs=fs;document.documentElement.style.setProperty('--fs',fs+'px')}
setFs(fs);
document.getElementById('plus').onclick=()=>setFs(fs+2);
document.getElementById('minus').onclick=()=>setFs(fs-2);
document.getElementById('theme').onclick=()=>body.classList.toggle('dark');
const mode=document.getElementById('mode');mode.value=localStorage.mode||'both';
function applyMode(){body.classList.remove('m-src','m-tgt');if(mode.value!=='both')body.classList.add('m-'+mode.value);localStorage.mode=mode.value}
mode.onchange=applyMode;applyMode();
const sb=document.getElementById('speak');
sb.onclick=()=>{speak=!speak;sb.classList.toggle('on',speak);
 if(speak&&'speechSynthesis' in window){const u=new SpeechSynthesisUtterance(' ');speechSynthesis.speak(u)}};
window.addEventListener('scroll',()=>{follow=innerHeight+scrollY>=document.body.scrollHeight-80});
const spoken=new Set();
function say(s){if(!speak||!('speechSynthesis' in window)||spoken.has(s.id)||!s.tgt)return;spoken.add(s.id);
 const u=new SpeechSynthesisUtterance(s.tgt);u.lang=s.lang==='zh'?'en-US':'zh-CN';u.rate=1.1;speechSynthesis.speak(u)}
function render(s){const e=document.getElementById('empty');if(e)e.remove();
 let el=segs.get(s.id);if(!el){el=document.createElement('div');el.className='seg';
  el.innerHTML='<div class="src"></div><div class="tgt"></div>';list.appendChild(el);segs.set(s.id,el)}
 el.querySelector('.src').textContent=s.src;el.querySelector('.tgt').textContent=s.tgt||'…';
 el.classList.toggle('live',!s.tgtFinal);if(s.tgtFinal)say(s);
 while(segs.size>300){const [k,v]=segs.entries().next().value;v.remove();segs.delete(k)}
 if(follow)scrollTo(0,document.body.scrollHeight)}
let retry=500;
function connect(){const ws=new WebSocket((location.protocol==='https:'?'wss://':'ws://')+location.host+'/ws');
 ws.onopen=()=>{dot.classList.add('on');retry=500};
 ws.onmessage=ev=>{const m=JSON.parse(ev.data);
  if(m.type==='history'){m.items.forEach(s=>{spoken.add(s.id);render(s)})}else if(m.type==='seg')render(m)};
 ws.onclose=()=>{dot.classList.remove('on');setTimeout(connect,retry);retry=Math.min(retry*2,8000)};
 ws.onerror=()=>ws.close()}
connect();
</script></body></html>''';
