const assert = require('node:assert/strict');
const { DatabaseSync } = require('node:sqlite');
const test = require('node:test');
const { createWordLookup } = require('./word-details');

test('occurrences list one book, or every book a page at a time', (context) => {
  const db = new DatabaseSync(':memory:');
  context.after(() => db.close());
  db.exec(`
    CREATE TABLE verses (book_id INTEGER, chapter INTEGER, verse INTEGER, translation TEXT, text TEXT);
    CREATE TABLE tokens (book_id INTEGER, chapter INTEGER, verse INTEGER, word_num INTEGER, corpus TEXT,
      surface TEXT, lemma TEXT, strong TEXT, translit TEXT, gloss TEXT, morph TEXT);
    CREATE TABLE study_entries (id INTEGER, source TEXT, senses TEXT, lang TEXT, lemma_key TEXT);
    CREATE TABLE study_sources (id TEXT, license TEXT, attribution TEXT, url TEXT, changes TEXT);
    CREATE TABLE study_strongs (entry_id INTEGER, strong TEXT);
    CREATE TABLE lex_brief (estrong TEXT, lang TEXT, lemma TEXT, morph TEXT, meaning_plain TEXT);
  `);
  const verse = db.prepare("INSERT INTO verses VALUES (?, ?, ?, 'GNT', ?)");
  const token = db.prepare("INSERT INTO tokens VALUES (?, ?, ?, ?, 'GNT', ?, 'ἀγαπάω', 'G0025', NULL, NULL, NULL)");
  // 60 verses in John and one in 1 John, each "ἠγάπησεν" or "ἀγαπᾷ".
  for (let number = 1; number <= 61; number++) {
    const [bookId, chapter, verseNumber] = number <= 60 ? [43, Math.ceil(number / 20), ((number - 1) % 20) + 1] : [62, 4, 10];
    const form = number % 2 ? 'ἠγάπησεν' : 'ἀγαπᾷ';
    verse.run(bookId, chapter, verseNumber, 'ὁ θεὸς ' + form);
    token.run(bookId, chapter, verseNumber, 3, form);
  }
  const books = new Map([[43, { id: 43, name: 'John', chapters: 21, testament: 'NT' }], [62, { id: 62, name: '1 John', chapters: 5, testament: 'NT' }]]);
  const { lookUpOccurrences } = createWordLookup(db, books);
  const word = [43, 1, 1, 7]; // "ἠγάπησεν" in John 1:1 of the fixture

  const john = lookUpOccurrences('GNT', ...word, 43, 'all');
  assert.equal(john.verses.length, 60);
  assert.equal(john.total, undefined);
  assert.deepEqual(john.verses[0], { bookId: 43, chapter: 1, verse: 1, offsets: [7] });

  const first = lookUpOccurrences('GNT', ...word, 'all', 'all');
  assert.deepEqual([first.total, first.page, first.pageSize, first.verses.length], [61, 1, 50, 50]);
  const second = lookUpOccurrences('GNT', ...word, 'all', 'all', 2);
  assert.equal(second.verses.length, 11);
  assert.deepEqual(second.verses.at(-1), { bookId: 62, chapter: 4, verse: 10, offsets: [7] });

  const exact = lookUpOccurrences('GNT', ...word, 'all', 'exact');
  assert.equal(exact.total, 31);
  assert.ok(exact.verses.every(({ bookId, chapter, verse: number }) => (((chapter - 1) * 20 + number) % 2 === 1) || bookId === 62));
  assert.equal(lookUpOccurrences('GNT', ...word, 'all', 'all', 3).verses.length, 0);
});
