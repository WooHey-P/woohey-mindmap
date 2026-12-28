// 실시간 편집 연산 — 앱 mindmap_core `model/ops.dart`와 같은 규칙(공용 벡터 test/fixtures/ops/*.json).
// 문서는 content.json 모양 그대로(노드 = {id, title, note, checked, style?, image?, folded, children, ...모르는 키}).
// 묶음은 원자적: 복사본에 차례로 적용, 끝에서 한 번 정리(dropDangling)·불변식. 어기면 null(묶음 거절).

export type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
export type Node = { id: string; title: string; note: string; checked: boolean | null; folded: boolean; children: Node[]; style?: Obj; image?: Obj; [k: string]: unknown };
export type Obj = { [k: string]: Json };
export type Doc = { root: Node; summaries: Obj[]; boundaries: Obj[]; relationships: Obj[]; floating: Obj[]; layout: Obj; [k: string]: unknown };
export type Op = Obj;

export const MAX_DEPTH = 512;
export const MAX_NODES = 20000;
const NODE_KEYS = new Set(['id', 'title', 'note', 'checked', 'style', 'image', 'folded', 'children']);
const LISTS = ['summaries', 'boundaries', 'relationships'] as const;

class Bad extends Error {}
const bad = (what: string): never => {
  throw new Bad(`연산 형식: ${what}`);
};

const isObj = (v: unknown): v is Obj => typeof v === 'object' && v !== null && !Array.isArray(v);
const copy = <T>(v: T): T => (v === undefined ? v : JSON.parse(JSON.stringify(v)));
// JSON 키는 자기 속성으로만 읽고 쓴다 — `o[k] = v`는 `__proto__`에서 프로토타입을 바꿔 Dart Map과 어긋난다
const own = (o: Record<string, unknown> | undefined, k: string): unknown => (o && Object.hasOwn(o, k) ? o[k] : undefined);
const def = (o: Record<string, unknown>, k: string, v: unknown) => Object.defineProperty(o, k, { value: v, enumerable: true, writable: true, configurable: true });

/** JSON 값 같음(키 순서 무관, 수는 값으로) — Dart `_same`과 같은 판정 */
export function same(x: unknown, y: unknown): boolean {
  if (x === undefined) x = null;
  if (y === undefined) y = null;
  if (Array.isArray(x)) return Array.isArray(y) && x.length === y.length && x.every((v, i) => same(v, y[i]));
  if (isObj(x)) {
    if (!isObj(y)) return false;
    const kx = Object.keys(x), ky = Object.keys(y);
    return kx.length === ky.length && kx.every((k) => Object.hasOwn(y, k) && same(x[k], y[k]));
  }
  return x === y;
}

type Ctx = { doc: Doc; ix: Map<string, Node>; parent: Map<Node, Node | null> };

function index(doc: Doc): Ctx {
  const ix = new Map<string, Node>(), parent = new Map<Node, Node | null>();
  const stack: [Node, Node | null][] = [[doc.root, null]];
  while (stack.length) {
    const [n, p] = stack.pop()!;
    ix.set(n.id, n);
    parent.set(n, p);
    for (const c of n.children) stack.push([c, n]);
  }
  return { doc, ix, parent };
}

const str = (op: Op, k: string): string => (typeof op[k] === 'string' ? (op[k] as string) : bad(k));
const strOrNull = (op: Op, k: string): string | null => (op[k] == null ? null : str(op, k));

/** 노드 JSON → 노드(Dart `decodeNode`와 같은 형식 검사·기본값). 자식은 없어야 함 */
function decodeNode(j: unknown): Node {
  if (!isObj(j)) return bad('node');
  const kids = j.children ?? [];
  if (!Array.isArray(kids)) return bad('children');
  if (kids.length) return bad('node');
  if (typeof j.id !== 'string') return bad('node.id');
  const s = (k: string) => (j[k] == null ? '' : typeof j[k] === 'string' ? (j[k] as string) : bad(`node.${k}`));
  const m = (k: string) => (j[k] == null ? undefined : isObj(j[k]) ? copy(j[k] as Obj) : bad(`node.${k}`));
  if (j.checked != null && typeof j.checked !== 'boolean') bad('node.checked');
  if (j.folded != null && typeof j.folded !== 'boolean') bad('node.folded');
  const n: Node = { id: j.id, title: s('title'), note: s('note'), checked: (j.checked as boolean | null) ?? null, folded: (j.folded as boolean | null) ?? false, children: [] };
  const style = m('style'), image = m('image');
  if (style) n.style = style;
  if (image) n.image = image;
  for (const [k, v] of Object.entries(j)) if (!NODE_KEYS.has(k)) def(n, k, copy(v));
  return n;
}

function checkValue(key: string, v: unknown) {
  const ok =
    key === 'folded'
      ? typeof v === 'boolean'
      : key === 'title' || key === 'note'
        ? typeof v === 'string' && !v.includes('\r')
        : key === 'checked'
          ? v == null || typeof v === 'boolean'
          : key === 'image'
            ? v == null || isObj(v)
            : key.startsWith('style.') && key.length > 6
              ? true
              : key.startsWith('extra.') && key.length > 6 && !NODE_KEYS.has(key.slice(6));
  if (!ok) bad(`set ${key}`);
}

function field(n: Node, key: string): unknown {
  switch (key) {
    case 'title':
    case 'note':
    case 'checked':
    case 'image':
    case 'folded':
      return n[key] ?? null;
  }
  return key.startsWith('style.') ? own(n.style, key.slice(6)) : own(n, key.slice(6));
}

function setField(n: Node, key: string, v: Json | undefined) {
  switch (key) {
    case 'title':
    case 'note':
      n[key] = v as string;
      return;
    case 'checked':
      n.checked = (v as boolean | null) ?? null;
      return;
    case 'folded':
      n.folded = v as boolean;
      return;
    case 'image':
      if (v == null) delete n.image;
      else n.image = copy(v as Obj);
      return;
  }
  const k = key.slice(6);
  if (key.startsWith('style.')) {
    const s: Obj = { ...(n.style ?? {}) };
    if (v == null) delete s[k];
    else def(s, k, copy(v));
    if (Object.keys(s).length) n.style = s;
    else delete n.style; // 빈 꾸밈은 없음(앱과 같게)
    return;
  }
  if (v == null) delete n[k];
  else def(n, k, copy(v));
}

function isAncestor(c: Ctx, a: Node, n: Node): boolean {
  for (let p = c.parent.get(n); p; p = c.parent.get(p)) if (p === a) return true;
  return false;
}

/** after 바로 뒤. null이면 맨 앞, 없거나 이 부모의 자식이 아니면 맨 뒤 */
function place(c: Ctx, p: Node, n: Node, after: string | null) {
  const a = after == null ? undefined : c.ix.get(after);
  const i = after == null ? 0 : a && c.parent.get(a) === p ? p.children.indexOf(a) + 1 : p.children.length;
  p.children.splice(i, 0, n);
  c.parent.set(n, p);
}

/** 하위 전체 JSON, 접기 제외(`del.if`) */
export function subtreeJson(n: Node): Json {
  const strip = (x: Node): Obj => {
    const o: Obj = {};
    for (const [k, v] of Object.entries(x)) if (k !== 'folded' && v !== undefined) def(o, k, k === 'children' ? (v as Node[]).map(strip) : (v as Json));
    return o;
  };
  return strip(n);
}

const ok = (op: Op, now: () => unknown) => !('if' in op) || same(now(), op.if);

function list(doc: Doc, name: string): Obj[] {
  if (!(LISTS as readonly string[]).includes(name)) bad('list');
  return doc[name] as Obj[];
}

/** 적용했으면 true, 대상이 없어 건너뛰면 false. 형식 오류는 Bad */
function apply(c: Ctx, op: Op): boolean {
  if (!isObj(op)) return bad('op');
  switch (op.op) {
    case 'set': {
      const n = c.ix.get(str(op, 'id'));
      const key = str(op, 'key');
      checkValue(key, op.value);
      if (!n || !ok(op, () => field(n, key))) return false;
      setField(n, key, op.value);
      return true;
    }
    case 'ins': {
      const node = decodeNode(op.node);
      const p = c.ix.get(str(op, 'parent'));
      const after = strOrNull(op, 'after');
      if (!p || c.ix.has(node.id)) return false;
      place(c, p, node, after);
      c.ix.set(node.id, node);
      return true;
    }
    case 'mov': {
      const n = c.ix.get(str(op, 'id')), p = c.ix.get(str(op, 'parent'));
      const after = strOrNull(op, 'after');
      if (!n || !p) return false;
      const from = c.parent.get(n);
      if (!from) return false;
      if (n === p || isAncestor(c, n, p) || after === n.id) return false; // 순환·자기 뒤
      if (!ok(op, () => from.id)) return false; // 되돌리기: 아직 내가 옮긴 부모 아래일 때만
      from.children.splice(from.children.indexOf(n), 1);
      place(c, p, n, after);
      return true;
    }
    case 'del': {
      const n = c.ix.get(str(op, 'id'));
      const from = n && c.parent.get(n);
      if (!n || !from || !ok(op, () => subtreeJson(n))) return false;
      from.children.splice(from.children.indexOf(n), 1);
      const stack = [n];
      while (stack.length) {
        const x = stack.pop()!;
        c.ix.delete(x.id);
        stack.push(...x.children);
      }
      return true;
    }
    case 'put': {
      const l = list(c.doc, str(op, 'list'));
      const item = op.item;
      if (!isObj(item) || typeof item.id !== 'string') return bad('item');
      const m = copy(item);
      const i = l.findIndex((e) => e.id === m.id);
      if (!ok(op, () => (i < 0 ? null : l[i]))) return false; // 되돌리기: 그 항목이 내가 바꾼 그대로일 때만
      if (i < 0) l.push(m);
      else l[i] = m;
      return true;
    }
    case 'drop': {
      const l = list(c.doc, str(op, 'list'));
      const id = str(op, 'id');
      const at = l.findIndex((e) => e.id === id);
      if (at < 0 || !ok(op, () => l[at])) return false;
      const i = l.length;
      const keep = l.filter((e) => e.id !== id);
      l.length = 0;
      l.push(...keep);
      return l.length !== i;
    }
    case 'lay':
      if (!ok(op, () => own(c.doc.layout, str(op, 'key')))) return false;
      c.doc.layout = { ...c.doc.layout, [str(op, 'key')]: copy(op.value ?? null) }; // null도 값(앱 setLayout과 같게)
      return true;
  }
  return bad('op');
}

export type BatchResult = { doc: Doc; skipped: number };

/** 묶음 적용. 원본은 그대로. 형식 오류·불변식 위반이면 null */
export function applyBatch(base: Doc, ops: unknown): BatchResult | null {
  if (!Array.isArray(ops)) return null;
  const doc = copy(base);
  const c = index(doc);
  let skipped = 0;
  try {
    for (const op of ops) if (!apply(c, op as Op)) skipped++;
  } catch (e) {
    if (e instanceof Bad) return null;
    throw e;
  }
  const re = index(doc);
  dropDangling(re);
  if (re.ix.size > MAX_NODES || checkInvariants(re) || !jsonDepthOk(doc)) return null;
  return { doc, skipped };
}

function rangeOf(c: Ctx, e: Obj): boolean {
  const p = c.ix.get(e.parent as string);
  if (!p) return false;
  const a = p.children.findIndex((x) => x.id === e.from), b = p.children.findIndex((x) => x.id === e.to);
  return !(a < 0 || b < a);
}

const isRange = (e: Obj) => 'from' in e;

/** 노드가 사라지거나 옮겨진 뒤 맞지 않게 된 요약·범위·관계선 정리(Dart `dropDangling`) */
function dropDangling(c: Ctx) {
  const d = c.doc;
  d.boundaries = d.boundaries.filter((b) => (isRange(b) ? rangeOf(c, b) : c.ix.has(b.node as string)));
  d.summaries = d.summaries.filter((x) => (isRange(x) ? rangeOf(c, x) : c.ix.has(x.parent as string)));
  d.relationships = d.relationships.filter((r) => c.ix.has(r.from as string) && c.ix.has(r.to as string));
}

const finite = (v: unknown) => typeof v === 'number' && Number.isFinite(v);

/** 문서 불변식(Dart `checkInvariants`). 틀리면 이유, 맞으면 null */
export function checkInvariants(c: Ctx): string | null {
  const d = c.doc;
  const seen = new Set<string>();
  const stack: [Node, number][] = [[d.root, 0]];
  while (stack.length) {
    const [n, depth] = stack.pop()!;
    if (depth > MAX_DEPTH) return '트리가 너무 깊습니다';
    if (!n.id || seen.has(n.id)) return '노드 id가 비었거나 겹칩니다';
    seen.add(n.id);
    if (n.title.includes('\r') || n.note.includes('\r')) return '제목·메모에 CR이 있습니다';
    for (const ch of n.children) stack.push([ch, depth + 1]);
  }
  const kinds = new Set<string>(), ranges = new Set<string>();
  const add = (id: unknown) => typeof id === 'string' && !kinds.has(id) && (kinds.add(id), true);
  for (const b of d.boundaries) {
    if (!add(b.id)) return '범위 id';
    if (isRange(b)) {
      if (!rangeOf(c, b)) return '범위 구간';
      const k = `b|${b.parent}|${b.from}|${b.to}`;
      if (ranges.has(k)) return '같은 구간 범위';
      ranges.add(k);
    } else if (!seen.has(b.node as string)) return '범위 노드';
    if (b.label != null && typeof b.label !== 'string') return '범위 이름';
  }
  for (const s of d.summaries) {
    if (!add(s.id)) return '요약 id';
    if (!seen.has(s.parent as string)) return '요약 노드';
    if (isRange(s)) {
      if (!rangeOf(c, s)) return '요약 구간';
      const k = `s|${s.parent}|${s.from}|${s.to}`;
      if (ranges.has(k)) return '같은 구간 요약';
      ranges.add(k);
    }
    if (s.label != null && typeof s.label !== 'string') return '요약 이름';
  }
  const whole = d.boundaries.filter((b) => !isRange(b)), all = d.summaries.filter((s) => !isRange(s));
  if (new Set(whole.map((b) => b.node)).size !== whole.length) return '한 노드에 범위 둘';
  if (new Set(all.map((s) => s.parent)).size !== all.length) return '한 노드에 요약 둘';
  for (const r of d.relationships) {
    if (!add(r.id)) return '관계선 id';
    if (!seen.has(r.from as string) || !seen.has(r.to as string) || r.from === r.to) return '관계선 끝';
    if (r.label != null && typeof r.label !== 'string') return '관계선 이름';
    const b = r.bend;
    if (b != null && (!isObj(b) || !finite(b.x) || !finite(b.y))) return '관계선 모양';
  }
  for (const f of d.floating) {
    if (!add(f.id)) return '떠 있는 토픽 id';
    if (typeof f.title !== 'string' || f.title.includes('\r')) return '떠 있는 토픽 제목';
    if (!finite(f.x) || !finite(f.y)) return '떠 있는 토픽 위치';
  }
  return null;
}

/** JSON 전체 깊이 ≤ maxDepth*2+8(Dart `checkJsonDepth`) */
function jsonDepthOk(j: unknown): boolean {
  const limit = MAX_DEPTH * 2 + 8;
  const stack: [unknown, number][] = [[j, 1]];
  while (stack.length) {
    const [v, d] = stack.pop()!;
    if (d > limit) return false;
    const xs = Array.isArray(v) ? v : isObj(v) ? Object.values(v) : [];
    for (const x of xs) if (typeof x === 'object' && x !== null) stack.push([x, d + 1]);
  }
  return true;
}

/** content.json 글자 → 문서(Dart decodeContent + migrateFloating과 같게). 형식·불변식이 틀리면 null.
 *  실시간 방 초기화에서 한 번 — 옛 floating 목록을 노드로 바꾸는 일을 서버가 한 번만 해서 모든 기기가 같은 id를 받는다 */
export function decodeDoc(text: string): Doc | null {
  try {
    const j = JSON.parse(text);
    if (!isObj(j) || typeof j.documentId !== 'string' || !jsonDepthOk(j)) return null;
    const lists = (k: string): Obj[] => {
      const v = j[k] ?? [];
      if (!Array.isArray(v) || !v.every(isObj)) bad(k);
      return copy(v as Obj[]);
    };
    const layout = j.layout ?? {};
    if (!isObj(layout)) return null;
    const doc: Doc = { documentId: j.documentId, root: node(j.root, 0), summaries: lists('summaries'), boundaries: lists('boundaries'), relationships: lists('relationships'), floating: lists('floating'), layout: copy(layout) };
    for (const [k, v] of Object.entries(j)) if (!Object.hasOwn(doc, k)) def(doc, k, copy(v));
    migrateFloating(doc);
    const c = index(doc);
    return checkInvariants(c) || c.ix.size > MAX_NODES ? null : doc;
  } catch {
    return null;
  }
}

function node(j: unknown, depth: number): Node {
  if (depth > MAX_DEPTH) return bad('depth');
  if (!isObj(j)) return bad('node');
  const kids = j.children ?? [];
  if (!Array.isArray(kids)) return bad('children');
  const n = decodeNode({ ...j, children: [] });
  n.children = kids.map((c) => node(c, depth + 1));
  return n;
}

const B32 = 'abcdefghijklmnopqrstuvwxyz234567';
function newId(prefix = 'n_'): string {
  const r = crypto.getRandomValues(new Uint8Array(26));
  return prefix + [...r].map((x) => B32[x & 31]).join('');
}

/** Dart TDoc.migrateFloating: 옛 floating 항목 → 루트 자식(style.float), 겹치는 id는 새 id, 모르는 키는 extra.floating */
function migrateFloating(doc: Doc) {
  if (!doc.floating.length) return;
  const ids = index(doc).ix;
  for (const f of doc.floating) {
    const { id, title, x, y } = f;
    const nid = typeof id === 'string' && !ids.has(id) && !doc.root.children.some((c) => c.id === id) ? id : newId();
    const rest: Obj = {};
    for (const [k, v] of Object.entries(f)) if (!['id', 'title', 'x', 'y'].includes(k)) def(rest, k, v);
    const n: Node = { id: nid, title: typeof title === 'string' ? title.replaceAll('\r', '') : '', note: '', checked: null, folded: false, children: [], style: { float: { x: finite(x) ? (x as number) : 0, y: finite(y) ? (y as number) : 0 } } };
    if (Object.keys(rest).length) n.floating = rest;
    doc.root.children.push(n);
  }
  doc.floating = [];
}
