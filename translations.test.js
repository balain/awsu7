const assert = require('node:assert/strict');
const test = require('node:test');
const {
  differingRanges, extractTranslationTags, formatTranslationTags, normalizeTranslationChoice, resolveTranslationTags,
} = require('./translations.js');

const available = ['NASB', 'KJV', 'ASV', 'LEB'];

test('trailing @ tags are split from the reference, case-insensitively', () => {
  assert.deepEqual(extractTranslationTags('John 3:16 @KJV @leb'), { reference: 'John 3:16', tags: ['KJV', 'LEB'] });
  assert.deepEqual(extractTranslationTags('John 3:16 @KJV, @LEB'), { reference: 'John 3:16', tags: ['KJV', 'LEB'] });
  assert.deepEqual(extractTranslationTags('Rom 8:1, 28'), { reference: 'Rom 8:1, 28', tags: [] });
  assert.deepEqual(extractTranslationTags('John 3@asv'), { reference: 'John 3', tags: ['ASV'] });
});

test('unknown or empty tags are errors, and repeats are dropped', () => {
  assert.deepEqual(resolveTranslationTags(['KJV', 'LEB', 'KJV'], available), { translations: ['KJV', 'LEB'] });
  assert.match(resolveTranslationTags(['XYZ'], available).error, /Unknown translation @XYZ/);
  assert.match(resolveTranslationTags([''], available).error, /Add a translation after @/);
});

test('tags format in a stable form for labels and history', () => {
  assert.equal(formatTranslationTags(['KJV', 'LEB']), ' @KJV @LEB');
  assert.equal(formatTranslationTags(undefined), '');
});

test('saved choices keep their order, drop missing translations, and never end up empty', () => {
  assert.deepEqual(normalizeTranslationChoice({ order: ['LEB', 'GONE', 'NASB'], selected: ['NASB', 'LEB'] }, available),
    { order: ['LEB', 'NASB', 'KJV', 'ASV'], selected: ['LEB', 'NASB'] });
  assert.deepEqual(normalizeTranslationChoice(null, available), { order: available, selected: ['NASB'] });
  assert.deepEqual(normalizeTranslationChoice({ selected: ['GONE'] }, available).selected, ['NASB']);
});

test('differences ignore case and punctuation and merge neighboring words', () => {
  const nasb = '"For God so loved the world, that He gave His only begotten Son';
  const kjv = 'For God so loved the world, that he gave his only begotten Son';
  assert.deepEqual(differingRanges(nasb, kjv), []);
  const leb = 'For in this way God loved the world, so that he gave his one and only Son';
  const marked = differingRanges(nasb, leb).map(([start, end]) => leb.slice(start, end));
  // "so" moved: NASB has "God so loved", LEB has "world, so that".
  assert.deepEqual(marked, ['in this way', 'so', 'one and']);
});
