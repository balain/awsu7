const { createHash } = require('node:crypto');
const { DatabaseSync } = require('node:sqlite');

const tokenizerVersion = 'nas95-words-v1';
const wordPattern = /[\p{L}\p{N}][\p{L}\p{M}\p{N}]*(?:['’][\p{L}\p{N}][\p{L}\p{M}\p{N}]*)*/gu;

function nas95Words(text) {
  return [...text.matchAll(wordPattern)].map(([word], i, matches) => ({
    wordNum: i + 1, text: word, start: matches[i].index, end: matches[i].index + word.length,
  }));
}

function fingerprints(db) {
  function hashRows(statement, ...parameters) {
    const hash = createHash('sha256');
    for (const row of statement.iterate(...parameters)) hash.update(JSON.stringify(Object.values(row)) + '\n');
    return hash.digest('hex');
  }
  const target = db.prepare(`
    SELECT book_id, chapter, verse, text FROM verses WHERE translation = 'NASB'
    ORDER BY book_id, chapter, verse
  `);
  const source = db.prepare(`
    SELECT book_id, chapter, verse, word_num, src_chapter, src_verse, src_part, surface, lemma
    FROM tokens WHERE corpus = ? ORDER BY book_id, chapter, verse, word_num
  `);
  return { NAS95: hashRows(target), WLC: hashRows(source, 'WLC'), GNT: hashRows(source, 'GNT') };
}

function validateFingerprints(db, expected) {
  const current = fingerprints(db);
  for (const [edition, digest] of Object.entries(current)) {
    if (expected?.[edition] !== digest) throw new Error(edition + ' alignment fingerprint does not match the database.');
  }
}

function createAlignmentIndex(path, db) {
  if (!path) return;
  const index = new DatabaseSync(path, { readOnly: true });
  try {
    const metadata = JSON.parse(index.prepare('SELECT manifest FROM alignment_metadata').get().manifest);
    if (metadata.version !== 1 || metadata.tokenizerVersion !== tokenizerVersion || typeof metadata.releaseId !== 'string' ||
        !/^[a-zA-Z0-9._-]+$/.test(metadata.releaseId)) throw new Error('Unsupported NAS95 alignment manifest.');
    validateFingerprints(db, metadata.fingerprints);
    const chapterGroups = index.prepare(`
      SELECT g.id, g.relation
      FROM alignment_source_members s JOIN alignment_groups g ON g.id = s.group_id
      WHERE s.corpus = ? AND s.book_id = ? AND s.chapter = ?
      GROUP BY g.id ORDER BY g.id
    `);
    const sourceMembers = index.prepare('SELECT * FROM alignment_source_members WHERE group_id = ? ORDER BY ordinal');
    const targetMembers = index.prepare('SELECT * FROM alignment_target_members WHERE group_id = ? ORDER BY ordinal');
    const verseText = db.prepare("SELECT text FROM verses WHERE translation = 'NASB' AND book_id = ? AND chapter = ? AND verse = ?");

    function chapter(corpus, bookId, chapter) {
      const texts = new Map();
      const byWord = new Map();
      const groups = Object.create(null);
      for (const { id, relation } of chapterGroups.all(corpus, bookId, chapter)) {
        const sources = sourceMembers.all(id).map((row) => ({
          ref: [row.book_id, row.chapter, row.verse], wordNum: row.word_num,
        }));
        const spans = [];
        for (const target of targetMembers.all(id)) {
          const ref = [target.book_id, target.chapter, target.verse];
          const key = ref.join(':');
          if (!texts.has(key)) texts.set(key, verseText.get(...ref)?.text);
          const previous = spans.at(-1);
          if (previous?.key === key && previous.wordNum + 1 === target.word_num) {
            previous.end = target.end;
            previous.wordNum = target.word_num;
          } else {
            spans.push({ ref, key, wordNum: target.word_num, start: target.start, end: target.end });
          }
        }
        groups[id] = {
          relation, sources,
          spans: spans.map(({ ref, start, end }) => ({ ref, start, end })),
          text: spans.map(({ key, start, end }) => texts.get(key).slice(start, end)).join(' … '),
        };
        for (const source of sources) {
          if (source.ref[0] !== bookId || source.ref[1] !== chapter) continue;
          const key = source.ref[2] + ':' + source.wordNum;
          if (!byWord.has(key)) byWord.set(key, []);
          byWord.get(key).push(id);
        }
      }
      return { groups, byWord, texts: Object.fromEntries(texts) };
    }

    return { metadata, chapter, close: () => index.close() };
  } catch (error) {
    index.close();
    throw error;
  }
}

module.exports = { tokenizerVersion, nas95Words, fingerprints, validateFingerprints, createAlignmentIndex };
