// .whmind(zip) → 마감 색인. 앱 인코더(core package.dart encodePackage)와 같은 형식만 읽는다:
// 첫 엔트리 mimetype(stored), manifest.json(format whmind), content.json(stored/deflate). 규칙은 앱과 같게 —
// 루트 트리만(간트 schedules()), end가 실제 있는 날짜(isIsoDate), checked === true 제외
export interface Deadline {
  nodeId: string;
  title: string;
  due: string;
}
export type Index = { state: 'ok'; rows: Deadline[] } | { state: 'none' | 'failed'; rows: [] };

const MIME = 'application/vnd.woohey.whmind+zip';
const maxContent = 16 * 1024 * 1024;
const maxDepth = 512; // 앱 invariants.dart maxDepth
const maxNodes = 20_000;
const maxDeadlines = 2_000;

class Bad extends Error {}

export async function indexWhmind(buf: ArrayBuffer): Promise<Index> {
  const b = new Uint8Array(buf);
  let entries: Map<string, Entry>;
  try {
    entries = central(b);
  } catch {
    // zip 머리(PK\x03\x04)로 시작하면 깨진 패키지, 아니면 zip이 아님(.md 맵 등)
    return { state: b.length >= 4 && b[0] === 0x50 && b[1] === 0x4b && b[2] === 3 && b[3] === 4 ? 'failed' : 'none', rows: [] };
  }
  try {
    const first = entries.values().next().value;
    // 물리적으로도 첫 엔트리(오프셋 0)·stored여야 한다
    if (!first || first.name !== 'mimetype' || first.local !== 0 || first.method !== 0 || new TextDecoder().decode(await data(b, first)) !== MIME) return { state: 'none', rows: [] };
    const manifest = entries.get('manifest.json');
    const content = entries.get('content.json');
    if (!manifest || !content) throw new Bad('entries');
    if (JSON.parse(new TextDecoder().decode(await data(b, manifest)))?.format !== 'whmind') throw new Bad('manifest');
    const doc = JSON.parse(new TextDecoder().decode(await data(b, content)));
    return { state: 'ok', rows: walk(doc?.root) };
  } catch {
    return { state: 'failed', rows: [] };
  }
}

/** 문서 JSON(content.json 모양) → 마감 색인(실시간 저장 — 패키지를 다시 풀지 않고). 한도를 넘으면 failed */
export function indexDoc(doc: unknown): Index {
  try {
    return { state: 'ok', rows: walk((doc as { root?: unknown })?.root) };
  } catch {
    return { state: 'failed', rows: [] };
  }
}

export interface Package {
  content: string;
  manifest: Record<string, unknown>;
  /** content·manifest·mimetype 밖의 모든 엔트리(resources/… 포함) */
  files: Map<string, Uint8Array>;
}

/** .whmind 전체 읽기(실시간 방 초기화). 형식이 아니면 null */
export async function readPackage(buf: ArrayBuffer): Promise<Package | null> {
  const b = new Uint8Array(buf);
  try {
    const entries = central(b);
    const first = entries.values().next().value;
    if (!first || first.name !== 'mimetype' || first.local !== 0 || first.method !== 0 || new TextDecoder().decode(await data(b, first)) !== MIME) return null;
    const m = entries.get('manifest.json'), c = entries.get('content.json');
    if (!m || !c) return null;
    const manifest = JSON.parse(new TextDecoder().decode(await data(b, m)));
    if (manifest?.format !== 'whmind') return null;
    const files = new Map<string, Uint8Array>();
    for (const e of entries.values()) {
      if (['mimetype', 'manifest.json', 'content.json'].includes(e.name) || e.name.endsWith('/')) continue;
      files.set(e.name, (await data(b, e)).slice());
    }
    return { content: new TextDecoder().decode(await data(b, c)), manifest, files };
  } catch {
    return null;
  }
}

/** zip 쓰기: mimetype(stored, 첫 엔트리) → manifest.json·content.json(deflate) → 나머지(stored, 이름 순). 앱 encodePackage와 같은 배치 */
export async function writePackage(manifest: Record<string, unknown>, content: string, files: Map<string, Uint8Array>): Promise<Uint8Array> {
  const enc = new TextEncoder();
  const list: [string, Uint8Array, boolean][] = [
    ['mimetype', enc.encode(MIME), false],
    ['manifest.json', enc.encode(JSON.stringify(manifest)), true],
    ['content.json', enc.encode(content), true],
    ...[...files.keys()].sort().map((k): [string, Uint8Array, boolean] => [k, files.get(k)!, false]),
  ];
  const locals: Uint8Array[] = [], cds: Uint8Array[] = [];
  let off = 0;
  for (const [name, raw, deflate] of list) {
    const nb = enc.encode(name);
    const body = deflate ? await compress(raw) : raw;
    const crc = crc32(raw);
    const h = new DataView(new ArrayBuffer(30));
    h.setUint32(0, 0x04034b50, true);
    h.setUint16(4, 20, true);
    h.setUint16(6, 0x0800, true); // UTF-8 이름
    h.setUint16(8, deflate ? 8 : 0, true);
    h.setUint16(12, 0x21, true); // DOS 1980-01-01(앱과 같은 고정 시각)
    h.setUint32(14, crc, true);
    h.setUint32(18, body.length, true);
    h.setUint32(22, raw.length, true);
    h.setUint16(26, nb.length, true);
    locals.push(new Uint8Array(h.buffer), nb, body);
    const c = new DataView(new ArrayBuffer(46));
    c.setUint32(0, 0x02014b50, true);
    c.setUint16(4, 20, true);
    c.setUint16(6, 20, true);
    c.setUint16(8, 0x0800, true);
    c.setUint16(10, deflate ? 8 : 0, true);
    c.setUint16(14, 0x21, true);
    c.setUint32(16, crc, true);
    c.setUint32(20, body.length, true);
    c.setUint32(24, raw.length, true);
    c.setUint16(28, nb.length, true);
    c.setUint32(42, off, true);
    cds.push(new Uint8Array(c.buffer), nb);
    off += 30 + nb.length + body.length;
  }
  const cdSize = cds.reduce((n, x) => n + x.length, 0);
  const e = new DataView(new ArrayBuffer(22));
  e.setUint32(0, 0x06054b50, true);
  e.setUint16(8, list.length, true);
  e.setUint16(10, list.length, true);
  e.setUint32(12, cdSize, true);
  e.setUint32(16, off, true);
  const parts = [...locals, ...cds, new Uint8Array(e.buffer)];
  const out = new Uint8Array(parts.reduce((n, x) => n + x.length, 0));
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out;
}

async function compress(raw: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await new Response(new Blob([raw]).stream().pipeThrough(new CompressionStream('deflate-raw'))).arrayBuffer());
}

export function isIsoDate(v: unknown): v is string {
  if (typeof v !== 'string') return false;
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
  if (!m) return false;
  const t = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  return t.getUTCFullYear() === +m[1] && t.getUTCMonth() === +m[2] - 1 && t.getUTCDate() === +m[3];
}

function walk(root: unknown): Deadline[] {
  const out: Deadline[] = [];
  const stack: [unknown, number][] = [[root, 0]];
  let seen = 0;
  const ids = new Set<string>();
  while (stack.length) {
    const [n, depth] = stack.pop()!;
    if (!n || typeof n !== 'object') throw new Bad('node');
    if (depth > maxDepth || ++seen > maxNodes) throw new Bad('size');
    const node = n as Record<string, unknown>;
    if (typeof node.id === 'string') {
      if (ids.has(node.id)) throw new Bad('dup id'); // 색인 기본키가 충돌해 저장이 막히지 않게 색인 실패로
      ids.add(node.id);
    }
    const sc = (node.style as Record<string, unknown> | undefined)?.schedule as Record<string, unknown> | undefined;
    if (sc && typeof sc === 'object' && isIsoDate(sc.end) && node.checked !== true && typeof node.id === 'string') {
      if (out.length >= maxDeadlines) throw new Bad('deadlines');
      out.push({ nodeId: node.id, title: firstLine(node.title), due: sc.end });
    }
    const kids = node.children ?? [];
    if (!Array.isArray(kids)) throw new Bad('children');
    for (let i = kids.length - 1; i >= 0; i--) stack.push([kids[i], depth + 1]);
  }
  return out;
}

const firstLine = (t: unknown) => [...(typeof t === 'string' ? t.split('\n')[0].trim() : '')].slice(0, 80).join('');

interface Entry {
  name: string;
  method: number;
  crc: number;
  csize: number;
  usize: number;
  local: number;
}

function central(b: Uint8Array): Map<string, Entry> {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  let eocd = -1;
  for (let i = b.length - 22; i >= Math.max(0, b.length - 22 - 65535); i--) {
    if (v.getUint32(i, true) === 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new Bad('eocd');
  const count = v.getUint16(eocd + 10, true);
  let p = v.getUint32(eocd + 16, true);
  const out = new Map<string, Entry>();
  for (let i = 0; i < count; i++) {
    if (v.getUint32(p, true) !== 0x02014b50) throw new Bad('cd');
    const nameLen = v.getUint16(p + 28, true);
    const name = new TextDecoder().decode(b.subarray(p + 46, p + 46 + nameLen));
    if (out.has(name)) throw new Bad('dup');
    out.set(name, {
      name,
      method: v.getUint16(p + 10, true),
      crc: v.getUint32(p + 16, true),
      csize: v.getUint32(p + 20, true),
      usize: v.getUint32(p + 24, true),
      local: v.getUint32(p + 42, true),
    });
    p += 46 + nameLen + v.getUint16(p + 30, true) + v.getUint16(p + 32, true);
  }
  return out;
}

async function data(b: Uint8Array, e: Entry): Promise<Uint8Array> {
  if (e.usize > maxContent) throw new Bad('big');
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  if (e.local + 30 > b.length || v.getUint32(e.local, true) !== 0x04034b50) throw new Bad('local');
  // local header가 중앙 디렉터리와 같은 엔트리인지(이름·압축 방식)
  const nameLen = v.getUint16(e.local + 26, true);
  if (v.getUint16(e.local + 8, true) !== e.method || new TextDecoder().decode(b.subarray(e.local + 30, e.local + 30 + nameLen)) !== e.name) throw new Bad('local name');
  const start = e.local + 30 + nameLen + v.getUint16(e.local + 28, true);
  const raw = b.subarray(start, start + e.csize);
  if (raw.length !== e.csize) throw new Bad('short');
  let out: Uint8Array;
  if (e.method === 0) out = raw;
  else if (e.method === 8) out = await inflate(raw);
  else throw new Bad('method');
  if (out.length !== e.usize || crc32(out) !== e.crc) throw new Bad('crc');
  return out;
}

/** 출력 상한을 넘으면 중단(압축 폭탄) */
async function inflate(raw: Uint8Array): Promise<Uint8Array> {
  const reader = new Blob([raw]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  const parts: Uint8Array[] = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.length;
    if (n > maxContent) {
      await reader.cancel();
      throw new Bad('big');
    }
    parts.push(value);
  }
  const out = new Uint8Array(n);
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out;
}

let table: Uint32Array | undefined;
function crc32(b: Uint8Array): number {
  if (!table) {
    table = new Uint32Array(256);
    for (let i = 0; i < 256; i++) {
      let c = i;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      table[i] = c >>> 0;
    }
  }
  let c = 0xffffffff;
  for (const x of b) c = table[(c ^ x) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
