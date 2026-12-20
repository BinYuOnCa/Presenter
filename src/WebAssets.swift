import Foundation

// MARK: - 内置网页

// stage.html 不存在时用的简易页面
let fallbackStageHTML = """
<!doctype html><html><head><meta charset="utf-8"><style>
html,body{margin:0;height:100%;background:#fff;color:blue;overflow:hidden;cursor:none;font-family:-apple-system,"PingFang SC",sans-serif}
#t{position:absolute;top:50%;left:0;right:0;transform:translateY(-50%);text-align:center;font-size:14vh;font-variant-numeric:tabular-nums}
</style></head><body><div id="t"></div><script>
var mode='clock',target=0,off=0;function p(n){return (n<10?'0':'')+n}
function r(){var n=new Date(Date.now()+off),s;if(mode==='welcome'){s='欢迎 · Welcome'}else if(mode==='countdown'){var l=Math.ceil((target-n.getTime())/1000);s=l>0?(p(Math.floor(l/60))+':'+p(l%60)):'敬拜马上开始!'}else{s=p(n.getHours())+':'+p(n.getMinutes())+':'+p(n.getSeconds())}var e=document.getElementById('t');if(e.textContent!==s){e.textContent=s}}
window.setMode=function(m,t,o){mode=m;target=Number(t)||0;off=Number(o)||0;r()};setInterval(r,50);r();
</script></body></html>
"""

// 滚动字幕的显示程序（投影字幕条和 OBS 叠加页共用）：从左到右写，一行写满整行向上滚动，写完的行不再变动
let captionRendererJS = #"""
(function () {
  'use strict';
  // 滚动字幕：从左到右写，一行写满就整行向上滚动；已经写完的行不再变动
  var box = document.getElementById('box');
  var phEl = document.getElementById('ph');
  var band = document.getElementById('band');
  var cfg = { lines: 3, fg: '#ffffff', bg: 'transparent', ph: '', margin: -1, hideEmpty: false, shadow: '' };
  var st = { e: -1, m: 'single', v: true };
  var canvas = document.createElement('canvas');
  var ctx = canvas.getContext('2d');
  var FAMILY = '-apple-system,BlinkMacSystemFont,"PingFang SC","Hiragino Sans GB","Helvetica Neue",Arial,sans-serif';
  var CLOSE = '，。！？、；：,.!?;:…）)》」』”’%】';
  var OPEN = '（(《「『“‘【';
  var WORD = /[A-Za-z0-9À-ɏЀ-ӿ'’_\-]+[.,!?;:%)\]}"”’]*|\s+|[\s\S]/g;

  function makeStream(id) {
    var clip = document.createElement('div');
    clip.className = 'clip';
    var inner = document.createElement('div');
    inner.className = 'inner t' + (id === 'a' ? ' orig' : '');
    clip.appendChild(inner);
    box.appendChild(clip);
    return { id: id, clip: clip, el: inner, done: [], open: '', raw: '', tail: '', n: 0, lh: 0, w: 0,
             font: '', total: -1, animK: 0, animUntil: 0, last: 0 };
  }
  var A = makeStream('a');   // 原文（本机识别）
  var B = makeStream('b');   // 译文 / Kaleo

  function width(s) { return ctx.measureText(s).width; }
  function fit(s, w) {
    var lo = 1, hi = s.length;
    while (lo < hi) {
      var mid = (lo + hi + 1) >> 1;
      if (width(s.slice(0, mid)) <= w) { lo = mid; } else { hi = mid - 1; }
    }
    return lo;
  }

  // 把文字排成行：英文按单词换行，中文可以在任何字之间换行；标点不放在行首，开括号不留在行尾
  function layout(x, text) {
    var out = [], cur = '', toks = text.match(WORD) || [], w = x.w;
    for (var i = 0; i < toks.length; i++) {
      var t = toks[i];
      if (/^\s+$/.test(t)) { if (cur && cur.charAt(cur.length - 1) !== ' ') { cur += ' '; } continue; }
      if (!cur) { cur = t; }
      else if (width(cur + t) <= w) { cur += t; continue; }
      else if (t.length <= 2 && CLOSE.indexOf(t.charAt(0)) >= 0) { cur += t; continue; }
      else {
        var line = cur.replace(/\s+$/, ''), carry = '';
        while (line.length > 1 && OPEN.indexOf(line.charAt(line.length - 1)) >= 0) {
          carry = line.charAt(line.length - 1) + carry;
          line = line.slice(0, -1);
        }
        out.push(line);
        cur = carry + t;
      }
      while (cur.length > 1 && width(cur) > w) {
        var k = fit(cur, w);
        out.push(cur.slice(0, k));
        cur = cur.slice(k);
      }
    }
    return { lines: out, open: cur };
  }

  function addText(x, s) {
    if (!s) { return; }
    x.raw += s;
    if (x.raw.length > 2400) { x.raw = x.raw.slice(-1600); }
    if (!x.w) { return; }
    ctx.font = x.font;
    var r = layout(x, x.open + s);
    for (var i = 0; i < r.lines.length; i++) { x.done.push(r.lines[i]); }
    if (x.done.length > 40) { x.done.splice(0, x.done.length - 40); }
    x.open = r.open;
  }

  function relayout(x) {
    x.done = []; x.open = ''; x.total = -1;
    if (!x.w || !x.raw) { return; }
    ctx.font = x.font;
    var r = layout(x, x.raw);
    x.done = r.lines.slice(-40);
    x.open = r.open;
  }

  function resetStream(x) {
    x.done = []; x.open = ''; x.raw = ''; x.tail = ''; x.total = -1; x.last = 0; x.animUntil = 0;
    x.el.innerHTML = '';
    x.el.style.transition = 'none';
    x.el.style.transform = 'translateY(0)';
  }

  function allLines(x) {
    ctx.font = x.font;
    var r = layout(x, x.open + x.tail);
    var arr = x.done.concat(r.lines);
    if (/\S/.test(r.open)) { arr.push(r.open); }
    return arr;
  }

  function render(x) {
    if (!x.n) { x.clip.style.display = 'none'; x.total = -1; return; }
    x.clip.style.display = 'block';
    var all = allLines(x), total = all.length, n = x.n, now = Date.now(), k = 0, extra = 0;
    if (x.total >= 0 && total > x.total) { k = Math.min(total - x.total, n); }
    x.total = total;
    if (k > 0) { extra = k; } else if (now < x.animUntil) { extra = x.animK; }
    var rows = all.slice(Math.max(0, total - n - extra));
    var el = x.el;
    while (el.childNodes.length < rows.length) {
      var d = document.createElement('div');
      d.className = 'ln';
      el.appendChild(d);
    }
    while (el.childNodes.length > rows.length) { el.removeChild(el.firstChild); }
    for (var i = 0; i < rows.length; i++) {
      var c = el.childNodes[i];
      if (c.textContent !== rows[i]) { c.textContent = rows[i]; }
      c.style.height = x.lh + 'px';
      c.style.lineHeight = x.lh + 'px';
    }
    if (k > 0) {
      el.style.transition = 'none';
      el.style.transform = 'translateY(' + (k * x.lh) + 'px)';
      void el.offsetHeight;
      el.style.transition = 'transform 320ms ease-out';
      el.style.transform = 'translateY(0)';
      x.animK = k;
      x.animUntil = now + 340;
    }
  }

  function hasText(x) { return x.n > 0 && x.total > 0; }

  function updateVisibility() {
    var any = hasText(A) || hasText(B);
    if (phEl) {
      phEl.textContent = cfg.ph;
      phEl.style.display = (!any && cfg.ph) ? 'flex' : 'none';
    }
    var show = st.v && (any || !cfg.hideEmpty);
    if (band) { band.style.opacity = show ? '1' : '0'; }
    else { document.body.style.opacity = st.v ? '1' : '0'; }
  }

  function setStream(x, n, lh, fs, w) {
    var font = '600 ' + fs + 'px ' + FAMILY;
    var changed = x.lh !== lh || x.w !== w || x.font !== font;
    x.n = n; x.lh = lh; x.w = w; x.font = font;
    x.el.style.font = font;
    x.clip.style.height = (n * lh) + 'px';
    if (changed) { relayout(x); }
  }

  function layoutAll() {
    if (cfg.margin >= 0) {
      box.style.left = cfg.margin + '%';
      box.style.right = cfg.margin + '%';
    }
    var H = box.clientHeight || window.innerHeight || 200;
    var W = box.clientWidth || window.innerWidth || 800;
    var lines = Math.max(1, cfg.lines), la = 0, lb = 0, m = st.m;
    if (m === 'both') {
      la = lines >= 2 ? Math.max(1, Math.floor(lines / 3)) : 0;
      lb = lines - la;
    } else if (m === 'original') {
      la = lines;
    } else {
      lb = lines;
    }
    var lh = Math.max(10, Math.floor(H * 0.88 / lines));
    var fs = Math.max(8, Math.floor(lh / 1.3));
    setStream(A, la, lh, fs, W);
    setStream(B, lb, lh, fs, W);
    if (phEl) { phEl.style.fontSize = Math.floor(fs * 0.8) + 'px'; }
    render(A); render(B); updateVisibility();
  }

  function applyStream(x, s) {
    if (!s) { return; }
    if (s.r) { x.done = []; x.open = ''; x.raw = ''; x.total = -1; }
    var add = s.add || [];
    for (var i = 0; i < add.length; i++) { addText(x, add[i]); }
    x.tail = s.t || '';
    if (typeof s.id === 'number') { x.last = s.id; }
  }

  // Presenter 送来的变化：e = 第几轮（变了就清空重来），m = 显示方式，v = 是否显示，
  // a / b = 原文 / 译文：add = 新定下来的文字，t = 还会变的最后一段，id = 已收到第几段
  window.capApply = function (d) {
    if (!d) { return; }
    if (d.e !== st.e) { st.e = d.e; resetStream(A); resetStream(B); }
    var modeChanged = !!d.m && d.m !== st.m;
    if (d.m) { st.m = d.m; }
    st.v = d.v !== false;
    applyStream(A, d.a);
    applyStream(B, d.b);
    if (modeChanged) { layoutAll(); } else { render(A); render(B); updateVisibility(); }
  };

  window.capState = function () { return { e: st.e, a: A.last, b: B.last }; };

  window.capStyle = function (o) {
    for (var k in o) { if (Object.prototype.hasOwnProperty.call(o, k)) { cfg[k] = o[k]; } }
    box.style.color = cfg.fg;
    if (phEl) { phEl.style.color = cfg.fg; }
    if (!band) { document.documentElement.style.background = cfg.bg; document.body.style.background = cfg.bg; }
    var sh = cfg.shadow;
    if (!sh) {
      var light = true;
      try {
        var mm = getComputedStyle(box).color.match(/\d+(\.\d+)?/g);
        light = (0.299 * mm[0] + 0.587 * mm[1] + 0.114 * mm[2]) > 140;
      } catch (e) {}
      sh = String(cfg.bg).toLowerCase() === 'transparent'
        ? (light ? '0 0 6px rgba(0,0,0,.95),0 0 2px #000' : '0 0 6px rgba(255,255,255,.95),0 0 2px #fff') : 'none';
    }
    box.style.textShadow = sh;
    layoutAll();
  };

  window.addEventListener('resize', layoutAll);
  layoutAll();
})();
"""#

let captionPageCSS = #"""
html,body{margin:0;height:100%;overflow:hidden;background:transparent}
.clip{position:relative;overflow:hidden;flex:none}
.inner{position:absolute;left:0;right:0;bottom:0;will-change:transform}
.ln{white-space:pre;overflow:hidden;text-align:left}
.t{font-weight:600}
.orig{opacity:.78}
"""#

// 投影上的字幕条（左右留白由 caption.marginPercent 决定）
let captionHTML = "<!doctype html><html><head><meta charset=\"utf-8\"><style>" + captionPageCSS + #"""
body{cursor:none}
#box{position:fixed;top:0;bottom:0;left:10%;right:10%;display:flex;flex-direction:column;justify-content:center}
#ph{position:fixed;left:0;right:0;top:0;bottom:0;display:none;align-items:center;justify-content:center;opacity:.35;font-weight:400;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","Hiragino Sans GB","Helvetica Neue",Arial,sans-serif}
</style></head><body><div id="box"></div><div id="ph"></div><script>
"""# + captionRendererJS + "</script></body></html>"

// OBS 浏览器来源用的字幕页：每 0.2 秒向 Presenter 取一次新文字；Presenter 没在运行时自动隐藏
let obsPollJS = #"""
(function () {
  var fails = 0;
  function poll() {
    var s = capState();
    fetch('/state?e=' + s.e + '&a=' + s.a + '&b=' + s.b, { cache: 'no-store' })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (d.style && typeof OBS_STYLE === 'string' && d.style !== OBS_STYLE) { location.reload(); return; }
        fails = 0; capApply(d); setTimeout(poll, 200);
      })
      .catch(function () {
        fails++;
        if (fails > 5) { var b = document.getElementById('band'); if (b) { b.style.opacity = '0'; } }
        setTimeout(poll, 1000);
      });
  }
  poll();
})();
"""#

/// CSS 里用的颜色值：去掉会破坏样式的字符
func cssValue(_ s: String) -> String {
    return String(s.filter { !";{}<>\"\\".contains($0) })
}

/// OBS 字幕页样式的标记：样式设置改了（重新读取设置后），OBS 里的网页发现标记不同就自己刷新
func obsStyleTag(_ o: OBSCaptionConfig) -> String {
    var k = o
    k.enabled = true
    k.port = 0
    k.visibility = ""
    var h: UInt64 = 1469598103934665603
    for b in String(describing: k).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return String(h, radix: 16)
}

func obsCaptionHTML(_ o: OBSCaptionConfig) -> String {
    let band = "#band{position:fixed;left:\(o.marginPercent)%;right:\(o.marginPercent)%;bottom:\(o.bottomPercent)%;"
        + "height:\(o.heightPercent)%;background:\(cssValue(o.background));border-radius:1.2vh;opacity:0;transition:opacity .4s}"
        + "#box{position:absolute;left:3%;right:3%;top:0;bottom:0;display:flex;flex-direction:column;justify-content:center}"
    let style = "{fg:\(jsString(o.color)),bg:'transparent',lines:\(o.lines),ph:'',margin:-1,hideEmpty:true,"
        + "shadow:'0 0 4px rgba(0,0,0,.85),0 0 1px #000'}"
    return "<!doctype html><html><head><meta charset=\"utf-8\"><title>Presenter 字幕</title><style>" + captionPageCSS + band
        + "</style></head><body><div id=\"band\"><div id=\"box\"></div></div><script>" + captionRendererJS
        + "\ncapStyle(\(style));\nvar OBS_STYLE = '\(obsStyleTag(o))';\n" + obsPollJS + "</script></body></html>"
}

// 注入到翻译网页里的脚本：找出“正在更新的文字列表”，把最新几段文字发给 Presenter
// __SELECTOR__ 会被替换成 config.json 里的 caption.textSelector（为空时自动寻找）
let captionSourceJS = #"""
(function () {
  'use strict';
  if (window.__presenterInstalled) { return; }
  window.__presenterInstalled = true;

  var SELECTOR = __SELECTOR__;
  var MAX_CHARS = 400;
  var WINDOW_MS = 30000;

  var events = [];
  var pick = null, pickPath = '', newestFirst = false, partSig = null;
  var lastText = null, lastChoose = 0, lastMute = 0, pageMode = false, selectorCount = -1;

  function post(m) {
    try { window.webkit.messageHandlers.presenter.postMessage(m); } catch (e) {}
  }
  function clean(s) { return String(s || '').replace(/\s+/g, ' ').trim(); }
  function hasText(el) { return /\S/.test(el.textContent || ''); }
  function textOf(el) { return clean(el.innerText !== undefined ? el.innerText : el.textContent); }
  function weightOf(s) { var n = clean(s).length; return n > 200 ? 200 : n; }
  var SKIP = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, BR: 1, SVG: 1, svg: 1, HEAD: 1, TITLE: 1 };
  // 真正显示在页面上的元素（innerText 对没显示的元素会返回原始内容，例如脚本代码，要排除）
  function rendered(el) {
    if (SKIP[el.tagName]) { return false; }
    try { return el.getClientRects().length > 0; } catch (e) { return false; }
  }
  function isBlock(el) {
    if (SKIP[el.tagName]) { return false; }
    var d = '';
    try { d = window.getComputedStyle(el).display; } catch (e) { return false; }
    return d !== 'none' && d.indexOf('inline') !== 0;
  }
  function sigOf(el) {
    var c = (typeof el.className === 'string') ? (el.className.trim().split(/\s+/)[0] || '') : '';
    return el.tagName + '.' + c;
  }
  // 子元素里“同一类、块级、有字”的最多数量（文字列表的特征）
  function homogeneous(el) {
    var counts = {}, reps = {}, best = 0, k, c;
    for (c = el.firstElementChild; c; c = c.nextElementSibling) {
      if (!hasText(c)) { continue; }
      k = sigOf(c);
      counts[k] = (counts[k] || 0) + 1;
      reps[k] = c;
    }
    for (k in counts) {
      if (Object.prototype.hasOwnProperty.call(counts, k) && counts[k] > best && isBlock(reps[k])) { best = counts[k]; }
    }
    return best;
  }
  function cssPath(el) {
    var parts = [];
    while (el && el.nodeType === 1 && el !== document.documentElement && parts.length < 12) {
      var s = el.tagName.toLowerCase();
      if (el.id) { parts.unshift(s + '#' + el.id); break; }
      if (typeof el.className === 'string' && el.className.trim()) {
        s += '.' + el.className.trim().split(/\s+/).slice(0, 2).join('.');
      }
      parts.unshift(s);
      el = el.parentElement;
    }
    return parts.join(' > ');
  }

  // 记录网页里每一次文字变化（新增的段落、正在更新的句子）
  var mo = new MutationObserver(function (list) {
    var now = Date.now();
    for (var i = 0; i < list.length; i++) {
      var m = list[i], el = m.target, anchor = m.target, w = 0, k, n, lastEl = null;
      if (m.type === 'characterData') {
        w = weightOf(m.target.data);
        el = m.target.parentElement;
        anchor = el ? el.parentElement : null;
      } else if (m.type === 'childList') {
        for (k = 0; k < m.addedNodes.length; k++) {
          n = m.addedNodes[k];
          if (n.nodeType === 1 || n.nodeType === 3) {
            w += weightOf(n.textContent);
            if (n.nodeType === 1) { lastEl = n; }
          }
        }
        if (w > 200) { w = 200; }
        if (lastEl) { el = lastEl; }
        anchor = m.target;   // 新内容加到了哪个元素里（整块重画时，新加的元素很快被替换，但它一般还在）
      }
      if (!w || !el || el.nodeType !== 1 || SKIP[el.tagName]) { continue; }
      events.push({ t: now, el: el, anchor: anchor, w: w });
    }
    if (events.length > 500) { events.splice(0, events.length - 500); }
  });
  mo.observe(document.documentElement, { subtree: true, childList: true, characterData: true });

  // 根据最近 30 秒的变化，找出字幕所在的列表
  function choose() {
    var now = Date.now(), i, live = [], total = 0;
    while (events.length && now - events[0].t > WINDOW_MS) { events.shift(); }
    for (i = 0; i < events.length; i++) {
      var ev = events[i], x = null;
      if (document.contains(ev.el)) { x = ev.el; }
      else if (ev.anchor && ev.anchor.nodeType === 1 && document.contains(ev.anchor)) { x = ev.anchor; }
      if (x) { live.push({ el: x, w: ev.w }); total += ev.w; }
    }
    if (!live.length) { return; }
    var score = new Map();
    for (i = 0; i < live.length; i++) {
      var a = live[i].el, d = 0;
      while (a && a !== document.documentElement && d < 30) {
        score.set(a, (score.get(a) || 0) + live[i].w);
        a = a.parentElement;
        d++;
      }
    }
    // 包含至少 60% 变化的最深的元素
    var need = total * 0.6, best = null, bestDepth = -1;
    score.forEach(function (s, el) {
      if (s < need) { return; }
      var depth = 0;
      for (var p = el; p; p = p.parentElement) { depth++; }
      if (depth > bestDepth) { best = el; bestDepth = depth; }
    });
    if (!best || best === document.body) { return; }   // 没有明显集中的变化：保持原来的
    // 往上最多 6 层，找“同类块级子元素”最多的那层（一段一段的字幕列表）
    var cand = null, candScore = 1, cur = best, lv;
    for (lv = 0; cur && cur !== document.body && cur !== document.documentElement && lv < 6; lv++) {
      var h = homogeneous(cur);
      if (h > candScore) { cand = cur; candScore = h; }
      cur = cur.parentElement;
    }
    if (!cand) {
      // 还没形成列表（例如第一句话，或网页只显示当前一句）：
      // 用变化所在的块级元素；如果往上有“两个以上子元素都在变”的元素（已完成的句子 + 正在说的句子），用它
      cand = best;
      while (cand && cand !== document.body && !isBlock(cand)) { cand = cand.parentElement; }
      var minW = total * 0.05;
      cur = cand;
      for (lv = 0; cur && cur !== document.body && lv < 3; lv++) {
        var active = 0;
        for (var c2 = cur.firstElementChild; c2; c2 = c2.nextElementSibling) {
          if ((score.get(c2) || 0) >= minW && isBlock(c2)) { active++; }
        }
        if (active >= 2) { cand = cur; break; }
        cur = cur.parentElement;
      }
      if (!cand || cand === document.body) { return; }
    }
    // 判断新内容加在列表顶部还是底部
    var child = live[live.length - 1].el;
    while (child && child.parentElement !== cand) { child = child.parentElement; }
    if (child) {
      var count = 0, at = -1;
      for (var c = cand.firstElementChild; c; c = c.nextElementSibling) {
        if (!hasText(c)) { continue; }
        if (c === child) { at = count; }
        count++;
      }
      if (count >= 2 && at === 0) { newestFirst = true; }
      else if (at >= 0 && at === count - 1) { newestFirst = false; }
    }
    // 每一段里如果有好几块（例如 说话人/时间 + 文字，或 原文 + 译文），只取“正在变化”的那一块
    var pc = {}, pn = 0, multi = new Map();
    for (i = 0; i < live.length; i++) {
      var node = live[i].el, prev = null;
      while (node && node.parentElement !== cand) { prev = node; node = node.parentElement; }
      if (!node || !prev || !isBlock(prev)) { continue; }
      if (!multi.has(node)) {
        var nb = 0;
        for (var q = node.firstElementChild; q; q = q.nextElementSibling) {
          if (hasText(q) && isBlock(q)) { nb++; }
        }
        multi.set(node, nb >= 2);
      }
      if (!multi.get(node)) { continue; }
      var sk = sigOf(prev);
      pc[sk] = (pc[sk] || 0) + live[i].w;
      pn += live[i].w;
    }
    var changed = cand !== pick;
    if (changed) { partSig = null; }
    if (pn > 0) {
      var top = null, topW = 0;
      for (var key in pc) {
        if (Object.prototype.hasOwnProperty.call(pc, key) && pc[key] > topW) { top = key; topW = pc[key]; }
      }
      var ps = topW >= pn * 0.7 ? top : null;
      if (ps !== partSig) { partSig = ps; changed = true; }
    } else {
      // 没有细节（整块重画）：看最近几段里哪一块的文字最多（例如文字比“说话人/时间”长得多）
      var lc = {}, lt = 0, seen = 0;
      for (var s2 = cand.lastElementChild; s2 && seen < 5; s2 = s2.previousElementSibling) {
        if (!rendered(s2)) { continue; }
        var nbk = 0, local = {}, sg;
        for (var q2 = s2.firstElementChild; q2; q2 = q2.nextElementSibling) {
          if (!hasText(q2) || !isBlock(q2)) { continue; }
          nbk++;
          sg = sigOf(q2);
          local[sg] = (local[sg] || 0) + clean(q2.textContent).length;
        }
        if (nbk < 2) { continue; }
        seen++;
        for (sg in local) {
          if (Object.prototype.hasOwnProperty.call(local, sg)) { lc[sg] = (lc[sg] || 0) + local[sg]; lt += local[sg]; }
        }
      }
      if (seen >= 2 && lt > 0) {
        var top2 = null, top2W = 0;
        for (var key2 in lc) {
          if (Object.prototype.hasOwnProperty.call(lc, key2) && lc[key2] > top2W) { top2 = key2; top2W = lc[key2]; }
        }
        var ps2 = top2W >= lt * 0.75 ? top2 : null;
        if (ps2 !== partSig) { partSig = ps2; changed = true; }
      }
    }
    if (changed) {
      pick = cand;
      pickPath = cssPath(cand) + (partSig ? '（每段取 ' + partSig + '）' : '');
      post({ type: 'status', path: pickPath, kids: cand.childElementCount, newestFirst: newestFirst });
    }
  }

  function segText(seg) {
    if (partSig) {
      var bits = [], len = 0;
      for (var k = seg.lastElementChild; k && len < MAX_CHARS; k = k.previousElementSibling) {
        if (sigOf(k) === partSig && rendered(k)) {
          var tt = textOf(k);
          if (tt) { bits.unshift(tt); len += tt.length + 1; }
        }
      }
      if (bits.length) { return bits.join(' '); }
    }
    return textOf(seg);
  }

  // 取最新的几段文字（按时间顺序，总长约 MAX_CHARS）
  function extract() {
    var parts = [], total = 0, c, t, i, nodes;
    if (SELECTOR) {
      try { nodes = document.querySelectorAll(SELECTOR); } catch (e) { nodes = []; }
      if (nodes.length !== selectorCount) {
        selectorCount = nodes.length;
        post({ type: 'status', path: 'selector: ' + SELECTOR + '（' + nodes.length + ' 个）', kids: nodes.length, newestFirst: false });
      }
      for (i = nodes.length - 1; i >= 0 && total < MAX_CHARS; i--) {
        t = textOf(nodes[i]);
        if (t) { parts.unshift(t); total += t.length + 1; }
      }
    } else {
      // 网页整块重画后原来的列表没了：马上重新找
      if (pick && !document.contains(pick)) { pick = null; try { choose(); } catch (e) {} }
      if (!pick) { return ''; }
      if (newestFirst) {
        for (c = pick.firstElementChild; c && total < MAX_CHARS; c = c.nextElementSibling) {
          if (!rendered(c)) { continue; }
          t = segText(c);
          if (t) { parts.unshift(t); total += t.length + 1; }
        }
      } else {
        for (c = pick.lastElementChild; c && total < MAX_CHARS; c = c.previousElementSibling) {
          if (!rendered(c)) { continue; }
          t = segText(c);
          if (t) { parts.unshift(t); total += t.length + 1; }
        }
      }
      if (!parts.length) {
        t = textOf(pick);
        if (t) { parts.push(t); }
      }
    }
    var text = clean(parts.join(' '));
    if (text.length > MAX_CHARS) { text = text.slice(text.length - MAX_CHARS); }
    return text;
  }

  function scrollToEnd() {
    try { window.scrollTo(0, newestFirst ? 0 : document.documentElement.scrollHeight); } catch (e) {}
    for (var el = pick; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
      if (el.scrollHeight > el.clientHeight + 2) { el.scrollTop = newestFirst ? 0 : el.scrollHeight; }
    }
  }

  function tick() {
    var now = Date.now(), text = '';
    if (!SELECTOR && now - lastChoose > 1000) {
      lastChoose = now;
      try { choose(); } catch (e) {}
    }
    try { text = extract(); } catch (e) {}
    // 有过文字之后，暂时取不到（网页重画中）就保留上一次的，不闪成空白
    if (text !== lastText && (text || !lastText)) {
      lastText = text;
      post({ type: 'text', text: text });
    }
    if (pageMode) { scrollToEnd(); }
    if (now - lastMute > 1000) {
      lastMute = now;
      var media = document.querySelectorAll('audio,video');
      for (var i = 0; i < media.length; i++) {
        try { media[i].muted = true; } catch (e) {}
      }
    }
  }

  window.__presenterSetMode = function (mode, zoom) {
    pageMode = (mode === 'page');
    document.documentElement.style.zoom = pageMode ? String(zoom || 1) : '';
  };
  window.__presenterDump = function () {
    return JSON.stringify({
      url: location.href, path: pickPath, newestFirst: newestFirst, selector: SELECTOR,
      sample: lastText || '', html: document.documentElement.outerHTML
    });
  };

  setInterval(tick, 250);
})();
"""#
