import { test } from 'node:test';
import assert from 'node:assert/strict';
import { hasTrack, hasYear, sortSongs } from '../src/sort.ts';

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
