const { createHash } = require('node:crypto');
const { createReadStream, readFileSync, openSync, closeSync, unlinkSync } = require('node:fs');
const { createInterface } = require('node:readline');
const { DatabaseSync } = require('node:sqlite');
const { tokenizerVersion, nas95Words, fingerprints, validateFingerprints } = require('../nas95-alignments');

function positive(value) {
  return Number.isSafeInteger(value) && value > 0;
}

function reference(value) {
  return Array.isArray(value) && value.length === 3 && positive(value[0]) && positive(value[1]) &&
    Number.isSafeInteger(value[2]) && value[2] >= 0;
}

function check(condition, message) {
  if (!condition) throw new Error(message);
}

function after(previous, current) {
  if (!previous) return true;
  for (let i = 0; i < current.length; i++) {
    if (previous[i] !== current[i]) return previous[i] < current[i];
  }
  return false;
}

async function hashFile(path) {
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest('hex');
}

async function importGroups(db, manifestPath, groupPath, outputPath) {
  const metadata = JSON.parse(readFileSync(manifestPath, 'utf8'));
  check(metadata.version === 1 && metadata.tokenizerVersion === tokenizerVersion &&
    typeof metadata.releaseId === 'string' && /^[a-zA-Z0-9._-]+$/.test(metadata.releaseId),
  'Unsupported NAS95 alignment manifest.');
  check(await hashFile(groupPath) === metadata.fileSha256, 'Alignment file checksum does not match.');
  validateFingerprints(db, metadata.fingerprints);

  closeSync(openSync(outputPath, 'wx'));
  let output;
  try {
    output = new DatabaseSync(outputPath, { enableForeignKeyConstraints: true });
    output.exec(`
      BEGIN;
      CREATE TABLE alignment_metadata (manifest TEXT NOT NULL);
      CREATE TABLE alignment_groups (id TEXT PRIMARY KEY, relation TEXT NOT NULL, provenance TEXT NOT NULL);
      CREATE TABLE alignment_source_members (
        group_id TEXT NOT NULL REFERENCES alignment_groups(id), ordinal INTEGER NOT NULL, corpus TEXT NOT NULL,
        book_id INTEGER NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL, word_num INTEGER NOT NULL,
        token_id INTEGER NOT NULL, source_ids TEXT NOT NULL, PRIMARY KEY (group_id, ordinal)
      );
      CREATE TABLE alignment_target_members (
        group_id TEXT NOT NULL REFERENCES alignment_groups(id), ordinal INTEGER NOT NULL,
        book_id INTEGER NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL, word_num INTEGER NOT NULL,
        start INTEGER NOT NULL, end INTEGER NOT NULL, PRIMARY KEY (group_id, ordinal)
      );
      CREATE INDEX alignment_by_source ON alignment_source_members (corpus, book_id, chapter, verse, word_num);
      CREATE INDEX alignment_by_target ON alignment_target_members (book_id, chapter, verse, word_num);
    `);
    output.prepare('INSERT INTO alignment_metadata VALUES (?)').run(JSON.stringify(metadata));
    const sourceToken = db.prepare(`
      SELECT id, src_chapter, src_verse, src_part FROM tokens
      WHERE corpus = ? AND book_id = ? AND chapter = ? AND verse = ? AND word_num = ?
    `);
    const targetVerse = db.prepare("SELECT text FROM verses WHERE translation = 'NASB' AND book_id = ? AND chapter = ? AND verse = ?");
    const group = output.prepare('INSERT INTO alignment_groups VALUES (?, ?, ?)');
    const source = output.prepare('INSERT INTO alignment_source_members VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
    const target = output.prepare('INSERT INTO alignment_target_members VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
    const lines = createInterface({ input: createReadStream(groupPath), crlfDelay: Infinity });
    let lineNum = 0;
    let groupCount = 0;
    let previousVerseKey;
    let previousWords;
    for await (const line of lines) {
      lineNum++;
      if (!line.trim()) continue;
      try {
        const record = JSON.parse(line);
        const { id, relation, source: originals, target: english, provenance } = record;
        check(typeof id === 'string' && /^[a-zA-Z0-9._:-]+$/.test(id), 'Invalid group ID.');
        check(Array.isArray(originals) && originals.length && Array.isArray(english) &&
          (relation === 'translation' && english.length || relation === 'no_direct_equivalent' && !english.length),
        'Invalid group members for relation.');
        check(typeof provenance?.reviewId === 'string' && provenance.reviewId.trim() &&
          ['bsb_projection', 'direct_review'].includes(provenance.method) &&
          Array.isArray(provenance.clearBibleGroupIds) && provenance.clearBibleGroupIds.every((value) => typeof value === 'string') &&
          (provenance.method !== 'bsb_projection' || provenance.clearBibleGroupIds.length),
        'Missing review provenance.');
        group.run(id, relation, JSON.stringify(provenance));
        let previous;
        for (const [i, member] of originals.entries()) {
          const { corpus, nativeRef, nativePart, canonicalRef, wordNum, upstreamIds } = member;
          check(['WLC', 'GNT'].includes(corpus) && corpus === originals[0].corpus && reference(canonicalRef) &&
            positive(wordNum) && Array.isArray(upstreamIds) && upstreamIds.every((value) => typeof value === 'string'),
          'Invalid source member.');
          const key = [...canonicalRef, wordNum];
          check(after(previous, key), 'Source members must be unique and in canonical order.');
          previous = key;
          const tokens = sourceToken.all(corpus, ...key);
          check(tokens.length === 1, 'Source token identity is missing or ambiguous.');
          const token = tokens[0];
          const expectedNative = token.src_chapter !== null && token.src_verse !== null
            ? [canonicalRef[0], token.src_chapter, token.src_verse] : null;
          check(JSON.stringify(nativeRef) === JSON.stringify(expectedNative) && (nativePart ?? null) === token.src_part,
            'Source native reference does not match.');
          source.run(id, i, corpus, ...key, token.id, JSON.stringify(upstreamIds));
        }
        previous = null;
        for (const [i, member] of english.entries()) {
          const { edition, canonicalRef, wordNum, start, end } = member;
          check(edition === 'NAS95' && reference(canonicalRef) && positive(wordNum), 'Invalid target member.');
          const key = [...canonicalRef, wordNum];
          check(after(previous, key), 'Target members must be unique and in canonical order.');
          previous = key;
          const verseKey = canonicalRef.join(':');
          if (verseKey !== previousVerseKey) {
            const row = targetVerse.get(...canonicalRef);
            check(row, 'Target verse is absent.');
            previousWords = nas95Words(row.text);
            previousVerseKey = verseKey;
          }
          const expected = previousWords[wordNum - 1];
          check(expected && start === expected.start && end === expected.end, 'Target span does not match the token.');
          target.run(id, i, ...key, start, end);
        }
        groupCount++;
      } catch (error) {
        throw new Error('Alignment line ' + lineNum + ' — ' + error.message);
      }
    }
    check(groupCount > 0, 'The alignment file contains no reviewed groups.');
    output.exec('COMMIT');
    return groupCount;
  } catch (error) {
    output?.close();
    output = undefined;
    unlinkSync(outputPath);
    throw error;
  } finally {
    output?.close();
  }
}

async function main() {
  const [command, dbPath, manifest, groups, output] = process.argv.slice(2);
  if (!dbPath || (command !== 'fingerprints' && (command !== 'import' || !manifest || !groups || !output))) {
    throw new Error('Usage: node scripts/build-nas95-alignments.js fingerprints <bcv.db>\n' +
      '       node scripts/build-nas95-alignments.js import <bcv.db> <manifest.json> <groups.jsonl> <output.db>');
  }
  const db = new DatabaseSync(dbPath, { readOnly: true });
  try {
    if (command === 'fingerprints') {
      console.log(JSON.stringify({ version: 1, tokenizerVersion, fingerprints: fingerprints(db) }, null, 2));
    } else {
      console.log('Imported ' + await importGroups(db, manifest, groups, output) + ' reviewed groups.');
    }
  } finally {
    db.close();
  }
}

if (require.main === module) {
  main().catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
module.exports = { importGroups };
