const assert = require('node:assert/strict');
const test = require('node:test');
const { historyBookName, historyQuery, historyText, normalizeQuery } = require('./history.js');

test('normalizes searches so repeats match', () => {
  assert.equal(normalizeQuery('  living   water '), 'living water');
  assert.equal(normalizeQuery('“living\nwater”'), '"living water"');
});

test('describes reference and search entries', () => {
  const reference = { label: 'John 3:16', requested: 1 };
  const search = { label: 'search|43|light shines', mode: 'search', query: 'light shines', book: '43' };
  const cross = { label: 'cross||love', mode: 'cross', query: 'love', book: '' };
  assert.equal(historyQuery(reference), 'John 3:16');
  assert.equal(historyQuery(search), 'light shines');
  assert.equal(historyBookName(search), 'John');
  assert.equal(historyBookName(cross), '');
  assert.equal(historyText(reference), 'John 3:16');
  assert.equal(historyText(search), 'Text: light shines · John');
  assert.equal(historyText(cross), 'Cross: love');
});
