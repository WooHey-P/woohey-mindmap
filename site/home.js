// Live map on the home page: the visitor's own tree, edited with the app's keys and re-laid out by each scroll step.
// Runs entirely in the browser; nothing is sent anywhere. main.js handles language and download buttons.
(() => {
  const $ = (id) => document.getElementById(id);
  const board = $('board');
  if (!board) return;
  const view = $('view'), world = $('world'), edgesSvg = $('edges'), nodesEl = $('nodes'), editor = $('editor');
  const outline = $('outline'), outlineWrap = $('outline-wrap'), mdEl = $('md'), announce = $('announce');
  const html = document.documentElement;
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const coarse = matchMedia('(pointer: coarse)').matches;
  const lang = () => (html.dataset.lang === 'en' ? 'en' : 'ko');
  const T = (ko, en) => (lang() === 'en' ? en : ko);

  // ---------- model ----------
  let seq = 0;
  const mk = (t, c = []) => ({ id: 'n' + ++seq, t, c });
  const SEED = {
    ko: ['여행 준비', [['짐', ['여권', '충전기']], ['일정', ['교토', '오사카']], ['예산']]],
    en: ['Trip plan', [['Packing', ['Passport', 'Charger']], ['Schedule', ['Kyoto', 'Osaka']], ['Budget']]],
  };
  const fromSeed = ([t, kids = []]) => mk(t, kids.map((k) => fromSeed(typeof k === 'string' ? [k] : k)));

  let root = mk(SEED[lang()][0]);
  let sel = root.id;
  let editing = null, editOrig = '', editNew = false;
  let touched = false; // the visitor changed the map — keep it across language switches
  const mark = () => { if (!ghost) touched = true; };
  let ghost = null; // the opening demo: null = not started, object = running, false = over
  let armed = false; // keyboard focus arrived by Tab: let Tab pass through until a map key is used

  function walk(fn, n = root, depth = 0, parent = null, branch = -1) {
    fn(n, depth, parent, branch);
    n.c.forEach((c, i) => walk(fn, c, depth + 1, n, depth === 0 ? i : branch));
  }
  function find(id) {
    let hit = null;
    walk((n, d, p) => { if (n.id === id) hit = { n, d, p }; });
    return hit;
  }

  // ---------- view state ----------
  const LABEL = { radial: '양쪽 방사형', right: '오른쪽 트리', left: '왼쪽 트리', down: '아래로 조직도', up: '위로 조직도', indent: '트리 구조도', timeline: '타임라인', fishbone: '피시본' };
  const CYCLE = ['right', 'down', 'indent', 'timeline', 'fishbone', 'left', 'up', 'radial'];
  let struct = 'radial', userStruct = null, conn = 'curve', rainbow = false, step = 'hero';
  const els = new Map(), size = new Map();
  let pos = new Map(), target = new Map(), rules = new Map();

  // ---------- DOM sync + measure ----------
  function sync() {
    const seen = new Set();
    walk((n, depth, p, branch) => {
      let el = els.get(n.id);
      if (!el) {
        el = document.createElement('div');
        el.className = 'node is-new';
        el.id = 'node-' + n.id;
        el.dataset.id = n.id;
        el.setAttribute('role', 'treeitem');
        nodesEl.append(el);
        els.set(n.id, el);
      }
      el.textContent = n.t || ' ';
      el.classList.toggle('node--root', depth === 0);
      el.classList.toggle('is-empty', !n.t);
      el.classList.toggle('is-editing', n.id === editing);
      el.setAttribute('aria-level', String(depth + 1));
      el.setAttribute('aria-selected', String(n.id === sel));
      if (rainbow && depth > 0) el.style.setProperty('--b', `var(--rb-${branch % 7})`);
      else el.style.removeProperty('--b');
      el.dataset.branch = depth > 0 ? String(branch % 7) : '';
      seen.add(n.id);
    });
    for (const [id, el] of els) if (!seen.has(id)) { el.remove(); els.delete(id); pos.delete(id); }
    for (const [id, el] of els) size.set(id, { w: el.offsetWidth, h: el.offsetHeight });
  }

  // ---------- layouts (positions are top-left corners; root near 0,0) ----------
  function computeLayout() {
    const P = new Map(), R = new Map(), mH = new Map(), mW = new Map();
    const S = (n) => size.get(n.id) || { w: 60, h: 32 };
    const GX = 44, GY = 12, OX = 16, OY = 44;
    const rs = S(root);
    const subH = (n) => {
      if (!mH.has(n.id)) mH.set(n.id, Math.max(S(n).h, stackH(n.c)));
      return mH.get(n.id);
    };
    const stackH = (list) => (list.length ? list.reduce((a, c) => a + subH(c), 0) + GY * (list.length - 1) : 0);
    const subW = (n) => {
      if (!mW.has(n.id)) mW.set(n.id, Math.max(S(n).w, rowW(n.c)));
      return mW.get(n.id);
    };
    const rowW = (list) => (list.length ? list.reduce((a, c) => a + subW(c), 0) + OX * (list.length - 1) : 0);

    function kidsH(list, x, midY, dir) {
      let y = midY - stackH(list) / 2;
      for (const c of list) {
        placeH(c, x, y, dir);
        R.set(c.id, dir > 0 ? { pa: 'r', ca: 'l', k: 'h' } : { pa: 'l', ca: 'r', k: 'h' });
        y += subH(c) + GY;
      }
    }
    function placeH(n, x, top, dir) {
      const s = S(n);
      const nx = dir > 0 ? x : x - s.w;
      const ny = top + subH(n) / 2 - s.h / 2;
      P.set(n.id, { x: nx, y: ny });
      kidsH(n.c, dir > 0 ? nx + s.w + GX : nx - GX, ny + s.h / 2, dir);
    }
    function placeV(n, left, top) {
      const s = S(n);
      P.set(n.id, { x: left + subW(n) / 2 - s.w / 2, y: top });
      let x = left + (subW(n) - rowW(n.c)) / 2;
      for (const c of n.c) {
        placeV(c, x, top + s.h + OY);
        R.set(c.id, { pa: 'b', ca: 't', k: 'v' });
        x += subW(c) + OX;
      }
    }

    switch (struct) {
      case 'right':
      case 'left': {
        const d = struct === 'right' ? 1 : -1;
        P.set(root.id, { x: d > 0 ? 0 : -rs.w, y: -rs.h / 2 });
        kidsH(root.c, d > 0 ? rs.w + GX : -rs.w - GX, 0, d);
        break;
      }
      case 'radial': {
        P.set(root.id, { x: -rs.w / 2, y: -rs.h / 2 });
        const k = Math.ceil(root.c.length / 2);
        kidsH(root.c.slice(0, k), rs.w / 2 + GX, 0, 1);
        kidsH(root.c.slice(k), -rs.w / 2 - GX, 0, -1);
        break;
      }
      case 'down':
      case 'up': {
        placeV(root, -subW(root) / 2, -rs.h / 2);
        if (struct === 'up') {
          for (const [id, p] of P) p.y = -p.y - size.get(id).h;
          for (const r of R.values()) Object.assign(r, { pa: 't', ca: 'b' });
        }
        break;
      }
      case 'indent': {
        let y = -rs.h / 2;
        const place = (n, d) => {
          P.set(n.id, { x: d * 30, y });
          if (d > 0) R.set(n.id, { pa: 'bl', ca: 'l', k: 'ind' });
          y += S(n).h + 10;
          n.c.forEach((c) => place(c, d + 1));
        };
        place(root, 0);
        break;
      }
      case 'timeline': {
        P.set(root.id, { x: 0, y: -rs.h / 2 });
        let cx = rs.w + 56, prev = root.id;
        root.c.forEach((c, i) => {
          const s = S(c), up = i % 2 === 1;
          P.set(c.id, { x: cx, y: -s.h / 2 });
          R.set(c.id, { k: 'line', from: prev });
          prev = c.id;
          let colW = s.w, yy = up ? -s.h / 2 - 14 : s.h / 2 + 14;
          const hang = (n, d) => n.c.forEach((g) => {
            const gs = S(g), gx = cx + 26 * d, gy = up ? yy - gs.h : yy;
            P.set(g.id, { x: gx, y: gy });
            R.set(g.id, { pa: up ? 'tl' : 'bl', ca: 'l', k: 'ind' });
            yy = up ? gy - 10 : gy + gs.h + 10;
            colW = Math.max(colW, gx - cx + gs.w);
            hang(g, d + 1);
          });
          hang(c, 1);
          cx += colW + 40;
        });
        break;
      }
      case 'fishbone': {
        P.set(root.id, { x: 0, y: -rs.h / 2 });
        let right = -44, minX = -44;
        root.c.forEach((c, i) => {
          const s = S(c), flip = i % 2 === 1, rows = [];
          const collect = (n, d) => n.c.forEach((g) => { rows.push([g, d]); collect(g, d + 1); });
          collect(c, 2);
          // laid out above the spine, then mirrored for the lower bones
          const stack = rows.reduce((a, [g]) => a + S(g).h + 8, 0);
          const cy = -(24 + stack + s.h), base = cy + s.h;
          const local = [];
          let yy = base + 8, colW = Math.max(s.w, 20 + SLOPE * -base);
          for (const [g, d] of rows) {
            const gs = S(g), gx = 20 + SLOPE * (yy + gs.h / 2 - base) + 12 + (d - 2) * 20;
            local.push([g, gx, yy, d]);
            yy += gs.h + 8;
            colW = Math.max(colW, gx + gs.w);
          }
          const x0 = right - colW;
          minX = Math.min(minX, x0);
          const Y = (y, h) => (flip ? -y - h : y);
          P.set(c.id, { x: x0, y: Y(cy, s.h) });
          R.set(c.id, { k: 'bone', flip });
          for (const [g, gx, gy, d] of local) {
            P.set(g.id, { x: x0 + gx, y: Y(gy, S(g).h) });
            R.set(g.id, d === 2 ? { k: 'rib', flip } : { pa: flip ? 'tl' : 'bl', ca: 'l', k: 'ind' });
          }
          if (flip) right = minX - 28;
        });
        break;
      }
    }
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const [id, p] of P) {
      const s = size.get(id);
      x0 = Math.min(x0, p.x); y0 = Math.min(y0, p.y);
      x1 = Math.max(x1, p.x + s.w); y1 = Math.max(y1, p.y + s.h);
    }
    return { P, R, box: { x0, y0, x1, y1 } };
  }
  const SLOPE = 0.45; // fishbone bones lean toward the head

  // ---------- edges ----------
  function anchor(id, w) {
    const p = pos.get(id), s = size.get(id);
    const midY = board.dataset.shape === 'plain' && id !== root.id ? p.y + s.h : p.y + s.h / 2; // underline topics connect at the line
    switch (w) {
      case 'r': return [p.x + s.w, midY];
      case 'l': return [p.x, midY];
      case 't': return [p.x + s.w / 2, p.y];
      case 'b': return [p.x + s.w / 2, p.y + s.h];
      case 'bl': return [p.x + 12, p.y + s.h];
      case 'tl': return [p.x + 12, p.y];
    }
  }
  const f = (v) => Math.round(v * 10) / 10;
  function flowPath([ax, ay], [bx, by], vertical) {
    switch (conn) {
      case 'straight': return `M${f(ax)} ${f(ay)}L${f(bx)} ${f(by)}`;
      case 'elbow': {
        if (vertical) { const m = (ay + by) / 2; return `M${f(ax)} ${f(ay)}V${f(m)}H${f(bx)}V${f(by)}`; }
        const m = (ax + bx) / 2;
        return `M${f(ax)} ${f(ay)}H${f(m)}V${f(by)}H${f(bx)}`;
      }
      case 'curve': {
        if (vertical) { const m = (ay + by) / 2; return `M${f(ax)} ${f(ay)}C${f(ax)} ${f(m)} ${f(bx)} ${f(m)} ${f(bx)} ${f(by)}`; }
        const m = (ax + bx) / 2;
        return `M${f(ax)} ${f(ay)}C${f(m)} ${f(ay)} ${f(m)} ${f(by)} ${f(bx)} ${f(by)}`;
      }
    }
  }
  function boneStart(id, flip) {
    const p = pos.get(id), s = size.get(id);
    return [p.x + 20, flip ? p.y : p.y + s.h];
  }
  function drawEdges() {
    const out = [];
    const rp = pos.get(root.id), rsz = size.get(root.id);
    const spineY = rp.y + rsz.h / 2;
    let spineX = Infinity;
    walk((n, d, p, branch) => {
      if (!p) return;
      const r = rules.get(n.id);
      if (!r || !pos.has(n.id) || !pos.has(p.id)) return;
      const tint = rainbow ? ` style="stroke:var(--rb-${branch % 7})"` : '';
      let dpath = '', cls = '';
      switch (r.k) {
        case 'h': dpath = flowPath(anchor(p.id, r.pa), anchor(n.id, r.ca), false); break;
        case 'v': dpath = flowPath(anchor(p.id, r.pa), anchor(n.id, r.ca), true); break;
        case 'ind': {
          const [ax, ay] = anchor(p.id, r.pa), [bx, by] = anchor(n.id, r.ca);
          dpath = `M${f(ax)} ${f(ay)}V${f(by)}H${f(bx)}`;
          break;
        }
        case 'line': {
          const [ax, ay] = anchor(r.from, 'r'), [bx, by] = anchor(n.id, 'l');
          dpath = `M${f(ax)} ${f(ay)}L${f(bx)} ${f(by)}`;
          cls = 'spine';
          break;
        }
        case 'bone': {
          const [ax, ay] = boneStart(n.id, r.flip);
          const bx = ax + SLOPE * Math.abs(spineY - ay);
          spineX = Math.min(spineX, pos.get(n.id).x);
          dpath = `M${f(ax)} ${f(ay)}L${f(bx)} ${f(spineY)}`;
          break;
        }
        case 'rib': {
          const [ax, ay] = boneStart(p.id, r.flip), [bx, by] = anchor(n.id, 'l');
          dpath = `M${f(ax + SLOPE * Math.abs(by - ay))} ${f(by)}H${f(bx)}`;
          break;
        }
      }
      out.push(`<path${cls ? ` class="${cls}"` : ''}${tint} d="${dpath}"/>`);
    });
    if (struct === 'fishbone' && spineX < Infinity) out.unshift(`<path class="spine" d="M${f(spineX - 16)} ${f(spineY)}H${f(rp.x)}"/>`);
    edgesSvg.innerHTML = out.join('');
  }

  // ---------- frame ----------
  function draw() {
    for (const [id, p] of pos) {
      const el = els.get(id);
      if (el) el.style.transform = `translate(${f(p.x)}px,${f(p.y)}px)`;
    }
    drawEdges();
    if (editing && pos.has(editing)) {
      const p = pos.get(editing), s = size.get(editing);
      editor.style.transform = `translate(${f(p.x)}px,${f(p.y)}px)`;
      editor.style.width = Math.max(s.w, 80) + 'px';
    } else if (pos.has(sel)) {
      const p = pos.get(sel);
      editor.style.transform = `translate(${f(p.x)}px,${f(p.y)}px)`;
      editor.style.width = '';
    }
  }

  let fitScale = 1, lastBox = null;
  function fit(box) {
    const W = view.clientWidth, H = view.clientHeight;
    if (!W || !H) return;
    const bw = box.x1 - box.x0, bh = box.y1 - box.y0, pad = W < 520 ? 24 : 48;
    fitScale = Math.max(0.35, Math.min(1.5, (W - pad) / bw, (H - pad) / bh));
    const tx = (W - bw * fitScale) / 2 - box.x0 * fitScale, ty = (H - bh * fitScale) / 2 - box.y0 * fitScale;
    world.style.transform = `translate(${f(tx)}px,${f(ty)}px) scale(${Math.round(fitScale * 1000) / 1000})`;
  }

  let anim = 0;
  const ease = (k) => (k < 0.5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2);
  function render(instant = false) {
    sync();
    const L = computeLayout();
    target = L.P;
    rules = L.R;
    lastBox = L.box;
    fit(L.box);
    const from = new Map();
    walk((n, d, p) => {
      const t = target.get(n.id);
      if (pos.has(n.id)) from.set(n.id, pos.get(n.id));
      else if (p && pos.has(p.id)) from.set(n.id, { ...pos.get(p.id) }); // new topics grow out of their parent
      else from.set(n.id, { ...t });
    });
    cancelAnimationFrame(anim);
    requestAnimationFrame(() => { for (const el of nodesEl.querySelectorAll('.is-new')) el.classList.remove('is-new'); });
    if (instant || reduce) {
      pos = new Map([...target].map(([id, p]) => [id, { ...p }]));
      draw();
    } else {
      const t0 = performance.now(), D = 520;
      const tick = (now) => {
        const k = Math.min(1, (now - t0) / D), e = ease(k);
        for (const [id, b] of target) {
          const a = from.get(id);
          pos.set(id, { x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e });
        }
        draw();
        if (k < 1) anim = requestAnimationFrame(tick);
      };
      anim = requestAnimationFrame(tick);
    }
    afterChange();
  }

  // ---------- derived views: outline, markdown, file name ----------
  const lines = () => {
    const out = [];
    walk((n, d) => out.push('  '.repeat(d) + n.t));
    return out.join('\n');
  };
  // Same shape as the app's export (mindmap_core md_codec exportMarkdown): root heading, then a nested list.
  // shortcut: titles are not escaped (a title like "- x" re-imports as a list); the app escapes them.
  function toMarkdown() {
    let md = `# ${root.t}\n`;
    if (root.c.length) md += '\n';
    walk((n, d) => { if (d > 0) md += `${'  '.repeat(d - 1)}- ${n.t}\n`; });
    return md;
  }
  const baseName = () => (root.t.trim() || T('새 맵', 'Untitled')).replace(/[\\/:*?"<>|\n]/g, '-').slice(0, 60);
  function afterChange() {
    const name = baseName() + '.whmind';
    for (const id of ['file-name', 'pack-name', 'outline-name']) $(id).textContent = name;
    if (document.activeElement !== outline) outline.value = lines();
    mdEl.textContent = toMarkdown();
    let count = 0;
    walk(() => count++);
    $('pack-count').textContent = T(`토픽 ${count}개`, `${count} topics`);
    $('struct-name').textContent = LABEL[struct];
  }

  // ---------- editing ----------
  function select(id, say = true) {
    sel = id;
    for (const [nid, el] of els) el.setAttribute('aria-selected', String(nid === id));
    if (editor) editor.setAttribute('aria-activedescendant', 'node-' + id);
    draw();
    if (say) {
      const h = find(id);
      if (h) announce.textContent = `${h.n.t || T('빈 토픽', 'empty topic')}, ${T(`${h.d + 1}단계`, `level ${h.d + 1}`)}`;
    }
  }
  function beginEdit(replace, isNew = false) {
    const h = find(sel);
    if (!h) return;
    editing = sel;
    editOrig = h.n.t;
    editNew = isNew;
    if (replace) h.n.t = editor.value;
    else editor.value = h.n.t;
    editor.classList.add('is-on');
    editor.classList.toggle('is-root', h.d === 0);
    render();
  }
  function onEditInput() {
    const h = editing && find(editing);
    if (!h) return;
    h.n.t = editor.value;
    mark();
    render();
  }
  function endEdit() {
    editing = null;
    editNew = false;
    editor.value = '';
    editor.classList.remove('is-on', 'is-root');
  }
  // returns false when the topic went away (an empty new topic is discarded, like the app's pending topic)
  function commit() {
    const h = editing && find(editing);
    if (!h) { endEdit(); return false; }
    h.n.t = editor.value.replace(/\s+$/, '');
    let kept = true;
    if (!h.n.t.trim()) {
      if (editNew && h.p) { removeNode(h.n.id); kept = false; }
      else h.n.t = editOrig;
    }
    endEdit();
    mark();
    render();
    return kept;
  }
  function cancel() {
    const h = editing && find(editing);
    const wasNew = editNew;
    if (h) h.n.t = editOrig;
    endEdit();
    if (h && wasNew && h.p) removeNode(h.n.id);
    render();
  }
  function add(how) {
    const h = find(sel);
    if (!h) return;
    const n = mk('');
    switch (how) {
      case 'child': h.n.c.push(n); break;
      case 'after':
      case 'before': {
        if (!h.p) { h.n.c.push(n); break; }
        const i = h.p.c.indexOf(h.n);
        h.p.c.splice(how === 'after' ? i + 1 : i, 0, n);
        break;
      }
      case 'parent': {
        if (!h.p) return;
        const i = h.p.c.indexOf(h.n);
        h.p.c[i] = n;
        n.c.push(h.n);
        break;
      }
    }
    mark();
    sel = n.id;
    editor.value = '';
    beginEdit(false, true);
    select(n.id, false);
    announce.textContent = T('새 토픽 입력', 'New topic');
  }
  function removeNode(id) {
    const h = find(id);
    if (!h || !h.p) return;
    const sibs = h.p.c, i = sibs.indexOf(h.n);
    sibs.splice(i, 1);
    sel = (sibs[i] || sibs[i - 1] || h.p).id;
  }
  function del() {
    if (sel === root.id) return;
    removeNode(sel);
    mark();
    render();
    select(sel);
  }
  function move(key) {
    const c = target.get(sel), cs = size.get(sel);
    if (!c) return;
    const cx = c.x + cs.w / 2, cy = c.y + cs.h / 2;
    let best = null, bd = Infinity;
    for (const [id, p] of target) {
      if (id === sel) continue;
      const s = size.get(id), dx = p.x + s.w / 2 - cx, dy = p.y + s.h / 2 - cy;
      let along, across;
      switch (key) {
        case 'ArrowLeft': along = -dx; across = Math.abs(dy); break;
        case 'ArrowRight': along = dx; across = Math.abs(dy); break;
        case 'ArrowUp': along = -dy; across = Math.abs(dx); break;
        case 'ArrowDown': along = dy; across = Math.abs(dx); break;
      }
      if (along <= 4) continue;
      const d = along + across * 2.5;
      if (d < bd) { bd = d; best = id; }
    }
    if (best) select(best);
  }

  // ---------- keyboard HUD ----------
  function hit(k) {
    const el = board.querySelector(`.hud kbd[data-k="${k}"]`);
    if (!el) return;
    el.classList.add('is-hit');
    clearTimeout(el._t);
    el._t = setTimeout(() => el.classList.remove('is-hit'), 220);
  }

  // ---------- input wiring ----------
  editor.addEventListener('keydown', (e) => {
    stopGhost();
    if (e.isComposing || e.keyCode === 229) return; // Korean composition: shortcuts stay out of the way
    if (e.key === 'Tab' && !armed && !editing) return; // arrived by Tab: keep normal focus order
    if (e.key !== 'Tab') armed = true;
    if (editing) {
      switch (e.key) {
        case 'Enter': if (e.shiftKey) return; e.preventDefault(); hit('Enter'); commit(); select(sel); return;
        case 'Tab': if (e.shiftKey) return; e.preventDefault(); hit('Tab'); if (commit()) add('child'); return;
        case 'Escape': e.preventDefault(); hit('Escape'); cancel(); select(sel); return;
        default: return;
      }
    }
    if (e.metaKey || e.ctrlKey) {
      if (e.key === 'Enter') { e.preventDefault(); hit('Enter'); add('parent'); }
      return;
    }
    if (e.altKey) return;
    switch (e.key) {
      case 'Tab': if (e.shiftKey) return; e.preventDefault(); hit('Tab'); add('child'); break;
      case 'Enter': e.preventDefault(); hit('Enter'); add(e.shiftKey ? 'before' : 'after'); break;
      case ' ':
      case 'F2': e.preventDefault(); hit('Space'); beginEdit(false); break;
      case 'Delete':
      case 'Backspace': e.preventDefault(); if (!e.repeat) { hit('Delete'); del(); } break;
      case 'Escape': e.preventDefault(); hit('Escape'); editor.blur(); break;
      case 'ArrowUp':
      case 'ArrowDown':
      case 'ArrowLeft':
      case 'ArrowRight': e.preventDefault(); hit('Arrow'); move(e.key); break;
    }
  });
  // Typing a letter on a selected topic replaces its title (the app does the same)
  editor.addEventListener('compositionstart', () => { if (!editing) beginEdit(true); });
  editor.addEventListener('input', () => { if (editing) onEditInput(); else beginEdit(true); });
  editor.addEventListener('focus', () => { board.classList.add('is-active'); stopGhost(); });
  editor.addEventListener('blur', () => {
    board.classList.remove('is-active');
    armed = false;
    if (editing && !ghost) commit();
  });
  view.addEventListener('scroll', () => { view.scrollTop = 0; view.scrollLeft = 0; }); // focusing the editor must not scroll the map

  let lastTap = { id: null, t: 0 };
  view.addEventListener('pointerdown', (e) => {
    if (e.target === editor) return;
    e.preventDefault(); // keep focus where it is; we move it below
    armed = true;
    let node = e.target.closest('.node');
    if (node && stopGhost()) { // the demo's topics were just replaced: find the same title in the fresh tree
      const text = node.textContent;
      node = [...els.values()].find((el) => el.textContent === text) || null;
    }
    if (editing) commit();
    if (node) {
      const now = performance.now(), again = lastTap.id === node.dataset.id && now - lastTap.t < 400;
      lastTap = { id: node.dataset.id, t: now };
      select(node.dataset.id);
      if (again) { beginEdit(false); editor.focus({ preventScroll: true }); return; }
    }
    if (!coarse) editor.focus({ preventScroll: true }); // phones: no keyboard until they ask to edit
  });
  for (const b of board.querySelectorAll('.touchbar [data-act]')) {
    b.addEventListener('click', () => {
      stopGhost();
      if (editing) commit();
      switch (b.dataset.act) {
        case 'child': add('child'); break;
        case 'sibling': add('after'); break;
        case 'edit': beginEdit(false); break;
        case 'delete': del(); return;
      }
      armed = true;
      editor.focus({ preventScroll: true });
    });
  }

  // ---------- outline ↔ map ----------
  outline.addEventListener('input', () => {
    stopGhost();
    if (editing) endEdit();
    const rows = outline.value.split('\n').filter((l) => l.trim());
    const ids = [];
    walk((n) => ids.push(n.id)); // reuse ids in order so topics glide instead of popping
    const fresh = (i, t) => ({ id: ids[i] || 'n' + ++seq, t, c: [] });
    const r = fresh(0, (rows[0] || '').trim());
    const stack = [r];
    rows.slice(1).forEach((line, i) => {
      const spaces = line.match(/^[ \t]*/)[0].replace(/\t/g, '  ').length;
      const d = Math.max(1, Math.min(Math.floor(spaces / 2), stack.length));
      const n = fresh(i + 1, line.trim());
      stack.length = d;
      stack[d - 1].c.push(n);
      stack.push(n);
    });
    root = r;
    if (!find(sel)) sel = root.id;
    mark();
    render();
  });

  // ---------- pickers ----------
  function press(groupId, attr, value) {
    for (const b of $(groupId).querySelectorAll(`[${attr}]`)) b.setAttribute('aria-pressed', String(b.getAttribute(attr) === value));
  }
  function setStruct(s, user) {
    if (user) userStruct = s;
    if (s === struct) return;
    struct = s;
    press('chips-struct', 'data-struct', s);
    render();
  }
  $('chips-struct').addEventListener('click', (e) => {
    const b = e.target.closest('[data-struct]');
    if (b) { stopGhost(); setStruct(b.dataset.struct, true); }
  });
  $('chips-theme').addEventListener('click', (e) => {
    const b = e.target.closest('[data-theme]');
    if (!b) return;
    board.dataset.theme = b.dataset.theme;
    press('chips-theme', 'data-theme', b.dataset.theme);
  });
  $('chips-shape').addEventListener('click', (e) => {
    const b = e.target.closest('[data-shape]');
    if (!b) return;
    board.dataset.shape = b.dataset.shape;
    press('chips-shape', 'data-shape', b.dataset.shape);
    render(); // sizes change with the shape
  });
  $('chips-conn').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    if (b.hasAttribute('data-rainbow')) {
      rainbow = !rainbow;
      b.setAttribute('aria-pressed', String(rainbow));
      board.classList.toggle('is-rainbow', rainbow);
    } else {
      conn = b.dataset.conn;
      press('chips-conn', 'data-conn', conn);
    }
    render();
  });
  press('chips-struct', 'data-struct', struct);
  press('chips-theme', 'data-theme', 'night');
  press('chips-shape', 'data-shape', 'rect');
  press('chips-conn', 'data-conn', 'curve');

  $('export').addEventListener('click', () => {
    const url = URL.createObjectURL(new Blob([toMarkdown()], { type: 'text/markdown;charset=utf-8' }));
    const a = Object.assign(document.createElement('a'), { href: url, download: baseName() + '.md' });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });

  // ---------- scroll steps ----------
  let cycleTimer = 0;
  function setStep(name) {
    if (name === step) return;
    step = name;
    board.dataset.step = name;
    $('stage').dataset.step = name;
    if (name !== 'hero') stopGhost();
    outlineWrap.hidden = name !== 'outline';
    clearInterval(cycleTimer);
    switch (name) {
      case 'hero': setStruct(userStruct || 'radial'); break;
      case 'structure': {
        if (userStruct) { setStruct(userStruct); break; }
        if (reduce) { setStruct('right'); break; }
        let i = 0;
        setStruct(CYCLE[i]);
        cycleTimer = setInterval(() => {
          if (userStruct || board.classList.contains('is-active')) return clearInterval(cycleTimer);
          setStruct(CYCLE[++i % CYCLE.length]);
        }, 2400);
        break;
      }
      case 'outline': setStruct(userStruct || 'right'); break;
      case 'style':
      case 'file': setStruct(userStruct || 'radial'); break;
    }
    render(); // the board size changed (outline dock)
  }
  const wide = matchMedia('(min-width: 960px)').matches;
  // The active step is the one crossing a line below the sticky map on phones, mid-screen on wide screens.
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) if (e.isIntersecting) setStep(e.target.dataset.step);
  }, { rootMargin: wide ? '-50% 0px -49% 0px' : '-72% 0px -27% 0px' });
  for (const s of document.querySelectorAll('.step')) io.observe(s);

  new ResizeObserver(() => { if (lastBox) fit(lastBox); }).observe(view);

  // ---------- the opening demo: the map types itself until the visitor takes over ----------
  const L_JAMO = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
  function* keystrokes(word) { // 짐 → ㅈ, 지, 짐 (what an IME shows while composing)
    let done = '';
    for (const ch of word) {
      const code = ch.charCodeAt(0) - 0xac00;
      if (code >= 0 && code < 11172) {
        const l = Math.floor(code / 588), v = Math.floor((code % 588) / 28), t = code % 28;
        yield done + L_JAMO[l];
        if (t) yield done + String.fromCharCode(0xac00 + l * 588 + v * 28);
      }
      done += ch;
      yield done;
    }
  }
  function script(l) {
    const [, kids] = SEED[l];
    const ops = [];
    kids.forEach((k, i) => {
      const [t, sub = []] = typeof k === 'string' ? [k] : k;
      ops.push(i === 0 ? 'Tab' : 'Enter', ['type', t], 'commit');
      sub.forEach((s, j) => ops.push(j === 0 ? 'Tab' : 'Enter', ['type', s], 'commit'));
      if (sub.length) ops.push('up');
    });
    ops.push('root');
    return ops;
  }
  function startGhost() {
    if (reduce || touched || ghost !== null || step !== 'hero') return finishSeed();
    const ops = script(lang());
    ghost = { timer: 0 };
    const next = () => {
      const op = ops.shift();
      if (op === undefined) { ghost = false; return; }
      let wait = 420;
      if (Array.isArray(op)) {
        const frames = [...keystrokes(op[1])];
        const typeOne = () => {
          editor.value = frames.shift();
          onEditInput();
          if (frames.length) ghost.timer = setTimeout(typeOne, 85);
          else ghost.timer = setTimeout(next, 260);
        };
        typeOne();
        return;
      }
      switch (op) {
        case 'Tab': hit('Tab'); add('child'); break;
        case 'Enter': hit('Enter'); add('after'); break;
        case 'commit': hit('Enter'); commit(); wait = 360; break;
        case 'up': hit('Arrow'); select(find(sel).p.id, false); break;
        case 'root': hit('Arrow'); select(root.id, false); break;
      }
      ghost.timer = setTimeout(next, wait);
    };
    ghost.timer = setTimeout(next, 700);
  }
  function stopGhost() {
    if (!ghost) return false;
    clearTimeout(ghost.timer);
    ghost = false;
    if (editing) endEdit();
    finishSeed();
    return true;
  }
  function finishSeed() {
    if (touched) return;
    for (const el of els.values()) el.remove();
    els.clear();
    pos.clear();
    root = fromSeed(SEED[lang()]);
    sel = root.id;
    render(true);
  }
  // Language switch: reseed in the new language unless the visitor already made it theirs
  new MutationObserver(() => {
    if (touched) return afterChange();
    if (ghost) { clearTimeout(ghost.timer); ghost = false; if (editing) endEdit(); }
    finishSeed();
  }).observe(html, { attributes: true, attributeFilter: ['data-lang'] });

  render(true);
  select(sel, false);
  const seen = new IntersectionObserver((entries) => {
    if (!entries.some((e) => e.isIntersecting)) return;
    seen.disconnect();
    startGhost();
  });
  seen.observe(board);
})();
