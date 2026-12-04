import { test } from 'node:test';
import assert from 'node:assert/strict';
import { albumYear, draw, hasAlbumYear, hasTrack, hasYear, sortAlbums, sortSongs } from '../src/sort.ts';

const songs = [
  { title: '夜曲', track: 1, year: 2005 },
  { title: '发如雪', track: 3, year: 2005 },
  { title: '枫', track: 6, year: 2005 },
];

test('音轨顺序按曲目号排，拼音顺序按中文拼音排', () => {
  assert.equal(hasTrack(songs), true);
  assert.deepEqual(sortSongs(songs, 'track').map((s) => s.title), ['夜曲', '发如雪', '枫']);
  assert.deepEqual(sortSongs(songs, 'pinyin').map((s) => s.title), ['发如雪', '枫', '夜曲']);
  assert.deepEqual(sortSongs(songs, 'reverse').map((s) => s.title), ['夜曲', '枫', '发如雪']);
});

test('没有曲目号的音源不装作有，年份缺失排到末尾', () => {
  assert.equal(hasTrack([{ title: '一' }, { title: '二' }]), false);
  const mixed = [{ title: '新', year: 2020 }, { title: '旧', year: 2000 }, { title: '不明', year: 0 }];
  assert.equal(hasYear(mixed), true);
  assert.deepEqual(sortSongs(mixed, 'old').map((s) => s.title), ['旧', '新', '不明']);
  assert.deepEqual(sortSongs(mixed, 'new').map((s) => s.title), ['不明', '新', '旧']);
});

test('默认顺序保持原样，排序不改原数组', () => {
  const copy = [...songs];
  assert.deepEqual(sortSongs(songs, 'default'), songs);
  assert.deepEqual(songs, copy);
});

const albums = [
  { name: '叶惠美', year: 2003 },
  { name: '范特西', year: 2001 },
  { name: '最伟大的作品', year: 2022 },
  { name: '合辑', year: undefined },
];

test('专辑按发行年份排，没有年份的排到最后', () => {
  assert.equal(hasAlbumYear(albums), true);
  assert.deepEqual(sortAlbums(albums, 'old').map((a) => a.name), ['范特西', '叶惠美', '最伟大的作品', '合辑']);
  assert.deepEqual(sortAlbums(albums, 'new').map((a) => a.name), ['最伟大的作品', '叶惠美', '范特西', '合辑']);
});

test('专辑按名字排，用拼音；默认保持原样', () => {
  assert.deepEqual(sortAlbums(albums, 'name').map((a) => a.name), ['范特西', '合辑', '叶惠美', '最伟大的作品']);
  assert.deepEqual(sortAlbums(albums, 'reverse').map((a) => a.name), ['最伟大的作品', '叶惠美', '合辑', '范特西']);
  assert.deepEqual(sortAlbums(albums, 'default'), albums);
});

test('一张专辑的年份取它最早的那首', () => {
  assert.equal(albumYear([2005, 2004, undefined, 0]), 2004);
  assert.equal(albumYear([undefined, 0]), undefined);
});

const many = Array.from({ length: 30 }, (_, i) => ({ title: `歌${i}` }));

test('随机打乱不丢歌，同一个种子打乱一次就稳定下来', () => {
  const once = sortSongs(many, 'random', 7);
  const again = sortSongs(many, 'random', 7);
  assert.deepEqual(once.map((s) => s.title), again.map((s) => s.title));
  assert.deepEqual([...once].map((s) => s.title).sort(), many.map((s) => s.title).sort());
  assert.notDeepEqual(once.map((s) => s.title), many.map((s) => s.title));
  assert.deepEqual(draw(many, 7).map((s) => s.title), once.map((s) => s.title));
  assert.deepEqual(many.map((s) => s.title), Array.from({ length: 30 }, (_, i) => `歌${i}`));
});

test('有的歌没曲目号时，有号的按号在前，没号的不动、留在后面', () => {
  const partial = [
    { title: '外一首' },
    { title: '第二' , track: 2 },
    { title: '再一首' },
    { title: '第一', track: 1 },
  ];
  assert.deepEqual(sortSongs(partial, 'track').map((s) => s.title), ['第一', '第二', '外一首', '再一首']);
});
