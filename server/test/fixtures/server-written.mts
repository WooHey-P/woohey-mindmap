// 앱(Dart) 디코더 교차 확인용 픽스처 만들기: node --experimental-strip-types test/fixtures/server-written.mts test/fixtures/server-written.whmind
import { writeFileSync } from 'node:fs';
import { writePackage } from '../../src/whmind.ts';
const png = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const doc = { documentId: 'd_x', root: { id: 'R', title: '루트', note: '', checked: null, folded: false, children: [{ id: 'a', title: '가', note: '메모', checked: true, folded: false, children: [], style: { schedule: { end: '2027-01-02' } } }] }, summaries: [], boundaries: [], relationships: [], floating: [], layout: {} };
const b = await writePackage({ format: 'whmind', formatVersion: 1, minReaderVersion: 1, generator: 'woohey-mindmap', custom: 1 }, JSON.stringify(doc), new Map([['notes/x.bin', new TextEncoder().encode('x')]]));
writeFileSync(process.argv[2], b);
