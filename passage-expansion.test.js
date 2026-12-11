const assert = require('node:assert/strict');
const test = require('node:test');
const { expansionBlocks, expansionControls, formatSpans } = require('./passage-expansion.js');

const span = (start, end = start, startChapter = 3, endChapter = startChapter) => ({ startChapter, start, endChapter, end });
const lastVerse = () => 36;
const summarize = (controls) => controls.map(({ kind, chapter, from, to, spans }) =>
  [kind, chapter + ':' + from + '-' + to, formatSpans(spans)]);

test('a single range gets earlier and later controls of up to 5 verses', () => {
  assert.deepEqual(summarize(expansionControls([span(16, 18)], lastVerse)), [
    ['earlier', '3:11-15', '11-18'],
    ['later', '3:19-23', '16-23'],
  ]);
});

test('controls stop at the chapter edges and never cross into another chapter', () => {
  assert.deepEqual(summarize(expansionControls([span(3, 33)], lastVerse)), [
    ['earlier', '3:1-2', '1-33'],
    ['later', '3:34-36', '3-36'],
  ]);
  assert.deepEqual(expansionControls([span(1, 36)], lastVerse), []);
});

test('whole-chapter lookups get no controls', () => {
  assert.deepEqual(expansionControls([{ startChapter: 3, start: 1, endChapter: 3, end: null }], lastVerse), []);
});

test('blocks 5 or fewer verses apart share one fill-in control', () => {
  assert.deepEqual(summarize(expansionControls([span(16), span(18, 20)], lastVerse)), [
    ['earlier', '3:11-15', '11-16, 18-20'],
    ['fill', '3:17-17', '16-20'],
    ['later', '3:21-25', '16, 18-25'],
  ]);
  assert.deepEqual(summarize(expansionControls([span(10), span(16)], lastVerse))[1], ['fill', '3:11-15', '10-16']);
});

test('blocks more than 5 verses apart each get their own controls', () => {
  assert.deepEqual(summarize(expansionControls([span(5), span(16)], lastVerse)), [
    ['earlier', '3:1-4', '1-5, 16'],
    ['later', '3:6-10', '5-10, 16'],
    ['earlier', '3:11-15', '5, 11-16'],
    ['later', '3:17-21', '5, 16-21'],
  ]);
});

test('blocks in different chapters never fill in across the chapter break', () => {
  const lastVerses = { 3: 36, 4: 54 };
  assert.deepEqual(summarize(expansionControls([span(36), span(1, 1, 4)], (chapter) => lastVerses[chapter])), [
    ['earlier', '3:31-35', '31-36, 4:1'],
    ['later', '4:2-6', '36, 4:1-6'],
  ]);
});

test('overlapping or touching spans are merged so no verse repeats', () => {
  assert.deepEqual(expansionBlocks([span(18, 20), span(16, 17), span(19)]), [span(16, 20)]);
  assert.equal(formatSpans(expansionControls([span(18, 20), span(16, 17)], lastVerse)[0].spans), '11-20');
});

test('labels match the reference parser format', () => {
  assert.equal(formatSpans([span(16, 18), span(20), span(2, 5, 4)]), '16-18, 20, 4:2-5');
  assert.equal(formatSpans([span(34, 2, 3, 4)]), '34-4:2');
});
