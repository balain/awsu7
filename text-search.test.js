const assert = require('node:assert/strict');
const { DatabaseSync } = require('node:sqlite');
const test = require('node:test');
const { createTextSearch, createIndexedVerseSearch } = require('./text-search');

test('search returns the text and highlights for each matching verse', (context) => {
  const db = new DatabaseSync(':memory:');
  context.after(() => db.close());
  db.exec(`
    CREATE TABLE verses (book_id INTEGER, chapter INTEGER, verse INTEGER, translation TEXT, text TEXT);
    CREATE VIRTUAL TABLE verses_fts USING fts5(text, content='verses');
    INSERT INTO verses VALUES
      (1, 1, 1, 'NASB', 'A wall stood here.'),
      (16, 1, 3, 'NASB', 'The wall was broken down.'),
      (16, 2, 8, 'NASB', 'They needed timber for the WALL.');
    INSERT INTO verses_fts (verses_fts) VALUES ('rebuild');
  `);

  const search = createTextSearch(db, new Map([[16, 'Nehemiah']]));
  const { total, matches } = search(new URLSearchParams({ q: 'wall', book: '16' }));
  assert.equal(total, 2);
  assert.deepEqual(matches, [
    { bookId: 16, chapter: 1, verse: 3, text: 'The wall was broken down.', highlights: [[4, 8]] },
    { bookId: 16, chapter: 2, verse: 8, text: 'They needed timber for the WALL.', highlights: [[27, 31]] },
  ]);
});

test('search reads the requested edition and rejects unsupported ones', (context) => {
  const db = new DatabaseSync(':memory:');
  context.after(() => db.close());
  db.exec(`
    CREATE TABLE verses (book_id INTEGER, chapter INTEGER, verse INTEGER, translation TEXT, text TEXT);
    CREATE VIRTUAL TABLE verses_fts USING fts5(text, content='verses');
    INSERT INTO verses VALUES
      (43, 3, 16, 'NASB', 'whoever believes in Him'),
      (43, 3, 16, 'KJV', 'whosoever believeth in him');
    INSERT INTO verses_fts (verses_fts) VALUES ('rebuild');
  `);

  const search = createTextSearch(db, new Map([[43, 'John']]), undefined, ['NASB', 'KJV']);
  assert.equal(search(new URLSearchParams({ q: 'believeth' })).total, 0);
  const kjv = search(new URLSearchParams({ q: 'believeth', edition: 'KJV' }));
  assert.equal(kjv.edition, 'KJV');
  assert.deepEqual(kjv.matches, [{ bookId: 43, chapter: 3, verse: 16, text: 'whosoever believeth in him', highlights: [[10, 19]] }]);
  assert.ok(search(new URLSearchParams({ q: 'him', edition: 'ASV' })).error);
});

test('search highlights a whole page at once and reuses sorted hits for later pages', (context) => {
  const db = new DatabaseSync(':memory:');
  context.after(() => db.close());
  db.exec(`
    CREATE TABLE verses (book_id INTEGER, chapter INTEGER, verse INTEGER, translation TEXT, text TEXT);
    CREATE VIRTUAL TABLE verses_fts USING fts5(text, content='verses');
  `);
  // Interleave editions so a page's rowid range also contains another edition's matches.
  const insert = db.prepare('INSERT INTO verses VALUES (1, 1, ?, ?, ?)');
  for (let verse = 30; verse >= 1; verse--) {
    insert.run(verse, 'NASB', 'light number ' + verse);
    insert.run(verse, 'KJV', 'the light ' + verse);
  }
  db.exec("INSERT INTO verses_fts (verses_fts) VALUES ('rebuild')");

  let finds = 0;
  const getSearch = (edition) => {
    const search = createIndexedVerseSearch(db, edition);
    return { ...search, find: (...args) => (finds++, search.find(...args)) };
  };
  const search = createTextSearch(db, new Map([[1, 'Genesis']]), getSearch, ['NASB', 'KJV']);
  const first = search(new URLSearchParams({ q: 'light' }));
  assert.equal(first.total, 30);
  assert.deepEqual(first.matches.map(({ verse }) => verse), Array.from({ length: 25 }, (_, index) => index + 1));
  for (const { verse, text, highlights } of first.matches) {
    assert.equal(text, 'light number ' + verse);
    assert.deepEqual(highlights, [[0, 5]]);
  }

  const second = search(new URLSearchParams({ q: '  light ', page: '2' }));
  assert.deepEqual(second.matches.map(({ verse }) => verse), [26, 27, 28, 29, 30]);
  assert.deepEqual(second.matches[0], { bookId: 1, chapter: 1, verse: 26, text: 'light number 26', highlights: [[0, 5]] });
  assert.equal(finds, 1);

  assert.equal(search(new URLSearchParams({ q: 'light', edition: 'KJV' })).matches[0].text, 'the light 1');
  assert.equal(search(new URLSearchParams({ q: 'light', book: '1' })).total, 30);
  assert.equal(finds, 3);
});
