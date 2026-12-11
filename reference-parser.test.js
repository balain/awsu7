const assert = require('node:assert/strict');
const test = require('node:test');
const { books, expandShorthand, parseReference, splitReferences } = require('./reference-parser.js');

// Kept in JSON so the iOS app's parser tests can use the same examples.
const cases = require('./reference-cases.json');

test('parses every example from the lookup table', () => {
  for (const { input, error, ...expected } of cases.parse) {
    if (error) assert.throws(() => parseReference(input), { message: error }, input);
    else assert.deepEqual(parseReference(input), expected, input);
  }
});

test('splits a submission into references', () => {
  for (const { input, references } of cases.split) assert.deepEqual(splitReferences(input), references, input);
});

test('expands shorthand from the last reference', () => {
  for (const { input, last, expanded, error } of cases.shorthand) {
    if (error) assert.throws(() => expandShorthand(input, last ?? undefined), { message: error }, input);
    else assert.equal(expandShorthand(input, last), expanded, input);
  }
});

test('every book name and code parses to its own book', () => {
  for (const [index, [code, name, chapters]] of books.entries()) {
    for (const value of [name, code]) {
      assert.equal(parseReference(value + ' ' + chapters).bookId, index + 1, value);
    }
  }
});
