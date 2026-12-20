// 실시간 연산: 앱 mindmap_core와 공용 벡터(test/fixtures/ops — 앱 test/ops_vectors_gen_test.dart가 만든다) + 서버만의 경계.
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { applyBatch, MAX_NODES, same, type Doc } from '../src/ops';

type Vec = { name: string; doc: Doc; ops: unknown[]; expect: Doc | null; skipped: number };
const vectors: Vec[] = JSON.parse(env.OPS_VECTORS);

describe('공용 벡터', () => {
  it('벡터가 있다', () => expect(vectors.length).toBeGreaterThan(20));
  for (const v of vectors) {
    it(v.name, () => {
      const r = applyBatch(v.doc, v.ops);
      if (v.expect == null) return expect(r).toBeNull();
      expect(r).not.toBeNull();
      expect(r!.doc).toEqual(v.expect);
      expect(r!.skipped).toBe(v.skipped);
    });
  }
});

const node = (id: string, children: unknown[] = []) => ({ id, title: id, note: '', checked: null, folded: false, children });
const doc = (kids: unknown[]): Doc => ({ documentId: 'd', root: node('R', kids), summaries: [], boundaries: [], relationships: [], floating: [], layout: {} }) as unknown as Doc;

describe('경계', () => {
  it('원본은 바뀌지 않는다', () => {
    const d = doc([node('a')]);
    const before = JSON.stringify(d);
    applyBatch(d, [{ op: 'set', id: 'a', key: 'title', value: 'A' }]);
    expect(JSON.stringify(d)).toBe(before);
  });

  it('노드 상한을 넘는 묶음은 거절', () => {
    const d = doc(Array.from({ length: MAX_NODES - 1 }, (_, i) => node(`n${i}`)));
    const ins = { op: 'ins', parent: 'R', after: null, node: { id: 'x', title: '', note: '', children: [] } };
    expect(applyBatch(d, [ins])).toBeNull();
    expect(applyBatch(d, [{ op: 'del', id: 'n0' }, ins])).not.toBeNull();
  });

  it('형식이 아닌 입력은 거절', () => {
    const d = doc([node('a')]);
    expect(applyBatch(d, 'x')).toBeNull();
    expect(applyBatch(d, [null])).toBeNull();
    expect(applyBatch(d, [{ op: 'set', id: 'a', key: 'extra.children', value: 1 }])).toBeNull();
    expect(applyBatch(d, [{ op: 'put', list: 'floating', item: { id: 'f' } }])).toBeNull();
    expect(applyBatch(d, [{ op: 'ins', parent: 'R', after: 3, node: { id: 'x' } }])).toBeNull();
  });

  it('같음은 키 순서·수 표기와 무관', () => {
    expect(same({ a: 1, b: [1, { c: null }] }, { b: [1.0, { c: null }], a: 1 })).toBe(true);
    expect(same({ a: 1 }, { a: 1, b: null })).toBe(false);
    expect(same(undefined, null)).toBe(true);
  });
});
