const { existsSync, mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, writeFileSync } = require('node:fs');
const { dirname, join, resolve } = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const { defaultIndexPath, hashFile, indexVersion, verseKey } = require('./cross-index');
const { originalKey } = require('./cross-query');

async function buildCrossIndex(sourcePath, outputPath = defaultIndexPath(sourcePath)) {
  const source = realpathSync(sourcePath);
  const output = resolve(outputPath);
  if (source === output || (existsSync(output) && realpathSync(output) === source)) {
    throw new Error('Choose a separate path for the index.');
  }
  if (existsSync(source + '-wal')) throw new Error('Use a closed Bible database without a write-ahead log.');
  const sourceHash = await hashFile(source);
  mkdirSync(dirname(output), { recursive: true });
  const temp = mkdtempSync(join(dirname(output), '.cross-index-'));
  const tempIndex = join(temp, 'index.db');
  const tempManifest = join(temp, 'manifest.json');
  const input = new DatabaseSync(source, { readOnly: true });
  const index = new DatabaseSync(tempIndex);
  try {
    index.exec(`
      PRAGMA journal_mode = OFF;
      PRAGMA synchronous = OFF;
      BEGIN;
      CREATE TABLE build (version INTEGER NOT NULL, source_hash TEXT NOT NULL);
      CREATE TABLE token_search_keys (
        id INTEGER PRIMARY KEY, corpus TEXT NOT NULL, verse_key INTEGER NOT NULL, word_num INTEGER NOT NULL,
        native_chapter INTEGER NOT NULL, native_verse INTEGER NOT NULL,
        surface TEXT, surface_key TEXT, lemma_key TEXT, strong TEXT
      );
    `);
    index.prepare('INSERT INTO build VALUES (?, ?)').run(indexVersion, sourceHash);
    const tokens = input.prepare('SELECT id, corpus, book_id, chapter, verse, word_num, ' +
      'src_chapter, src_verse, surface, lemma, strong FROM tokens WHERE corpus IN (\'WLC\', \'LXX\', \'GNT\')');
    const insert = index.prepare('INSERT INTO token_search_keys VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)');
    for (const { id, corpus, book_id: bookId, chapter, verse, word_num: position,
      src_chapter: nativeChapter, src_verse: nativeVerse, surface, lemma, strong } of tokens.iterate()) {
      if (bookId < 1 || bookId > 66 || chapter < 0 || chapter > 255 || verse < 0 || verse > 255) {
        throw new Error('Unsupported canonical coordinates on token ' + id);
      }
      const hasNative = nativeChapter !== null && nativeVerse !== null;
      const form = searchable(surface) ? surface.normalize('NFC') : null;
      insert.run(id, corpus, verseKey(bookId, chapter, verse), position,
        hasNative ? nativeChapter : chapter, hasNative ? nativeVerse : verse,
        form, form ? originalKey(corpus, form) || null : null,
        searchable(lemma) ? originalKey(corpus, lemma) || null : null, searchable(strong) ? strong : null);
    }
    index.exec(`
      CREATE UNIQUE INDEX token_position ON token_search_keys(corpus, verse_key, word_num);
      CREATE INDEX token_surface ON token_search_keys(corpus, surface_key, verse_key);
      CREATE INDEX token_lemma ON token_search_keys(corpus, lemma_key, verse_key);
      CREATE INDEX token_strong ON token_search_keys(corpus, strong, verse_key);
      CREATE TABLE verse_coverage (
        corpus TEXT, verse_key INTEGER, fields INTEGER, PRIMARY KEY (corpus, verse_key)
      ) WITHOUT ROWID;
      INSERT INTO verse_coverage SELECT corpus, verse_key,
        min(surface_key IS NOT NULL) | (min(lemma_key IS NOT NULL) << 1) | (min(strong IS NOT NULL) << 2)
        FROM token_search_keys GROUP BY corpus, verse_key HAVING count(surface_key) > 0;
      ANALYZE;
      COMMIT;
    `);
    const coverage = index.prepare('SELECT corpus, count(*) AS tokens, count(surface_key) AS surface, ' +
      'count(lemma_key) AS lemma, count(strong) AS strong FROM token_search_keys GROUP BY corpus').all();
    if (existsSync(source + '-wal') || await hashFile(source) !== sourceHash) {
      throw new Error('The Bible database changed during indexing.');
    }
    const indexHash = await hashFile(tempIndex);
    writeFileSync(tempManifest, JSON.stringify({ indexVersion, sourceHash, indexHash, coverage }, null, 2) + '\n');
    renameSync(tempIndex, output);
    renameSync(tempManifest, output + '.json');
    return coverage;
  } finally {
    index.close();
    input.close();
    rmSync(temp, { recursive: true, force: true });
  }
}

function searchable(value) {
  return value && /[\p{L}\p{N}]/u.test(value);
}

if (require.main === module) {
  const source = process.argv[2] || process.env.BIBLE_DB_PATH || join(__dirname, 'data', 'bcv.db');
  const output = process.argv[3] || process.env.CROSS_SEARCH_DB_PATH || defaultIndexPath(source);
  buildCrossIndex(source, output).then((coverage) => {
    console.log('Cross-language index written to ' + resolve(output));
    console.table(coverage);
  }).catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}

module.exports = { buildCrossIndex };
