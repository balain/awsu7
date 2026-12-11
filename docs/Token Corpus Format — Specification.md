# Token Corpus Format — Specification

Nov 28, 2026 · @John

## 1. Purpose and scope

The Token Corpus Format (TCF) stores tagged Bible texts as read-only integer columns, one value per word. Morphology, proximity and cross-version searches then run in milliseconds on a 1 vCPU / 1 GB VPS or inside a browser. A prototype over the MorphGNT Greek NT (137,554 words) came to 1.9 MB and answered morphology-plus-proximity queries in under 1 ms.

**Goals**

- Hold the tagged Hebrew OT, the tagged Greek NT and one English version, with alignments, in 30 MB or less on disk (estimate: about 27 MB, section 11).
- Answer the benchmark query set (section 13) at p95 under 20 ms on the target VPS.
- Load the same files, unchanged, in a Node server and in a browser.
- Express any combination of lemma, inflected form, morphology, word distance, verse scope and version.
- Rebuild every byte from the source data plus the build configuration.

**Non-goals**

- Editing texts in place. A changed source means a rebuild.
- User notes, highlights and bookmarks. Those live in a separate store keyed by canonical verse.
- Relevance ranking. Results come back in canonical order.
- Deploying licensed texts (NA28, BHS, NASB) to any server other people can reach.

**Design principles**

1. **Columnar.** Each word attribute is its own array, so a query touches only the columns it needs.
2. **Fixed width, little-endian.** Every element can be addressed directly by position, with no parsing.
3. **Immutable.** Files never change after a build; new data means a new build with new content hashes.
4. **One canonical verse space.** Every version maps into it, and that is what makes cross-version queries possible.
5. **The sources are the truth.** Tokens, tags and alignments come from upstream data. TCF adds no interpretation of its own.

## 2. Terminology and identifiers

Every ID in TCF is a dense integer starting at 0. Its width is the smallest of uint8, uint16 or uint32 that fits the count, and the file header records that width.

| Term | Meaning | Type |
| --- | --- | --- |
| Corpus | One tagged text, such as `sblgnt`, `wlc` or `bsb`. It is a directory of column files plus a manifest. | directory |
| Token | One orthographic word as it is printed, the unit for counting word distance. Punctuation is not a token. A Hebrew word with attached prefixes (בְּ/רֵאשִׁית) is one token. | — |
| Position | A token's index within its corpus: 0 to N − 1, in reading order. | uint32 |
| Form | A distinct display string, with accents and pointing exactly as in the source. | form ID |
| Search key | A form after search normalization (section 5). Several forms share one key. | key ID |
| Lemma | The dictionary form a token belongs to, as the source tags it. | lemma ID |
| Morph code | A token's parsing packed into bit fields (section 4). | uint32 or uint64 |
| Native verse | A verse in the corpus's own versification, numbered 0 to V − 1 in reading order. | uint32 |
| Reference | A packed book/chapter/verse: `book << 24 \| chapter << 16 \| verse << 8 \| part`. Sorting by this number gives canonical order. Part is 0 unless a source splits a verse (a, b). | uint32 |
| Canonical verse | A verse in the shared canonical space (section 6), numbered 0 to C − 1. | uint32 |
| Link group | One alignment record: a set of source tokens translated by a set of target tokens. | group ID |

Books are numbered 1–39 (Genesis–Malachi) and 40–66 (Matthew–Revelation), the numbering the Clear-Bible alignment data uses. MorphGNT numbers Matthew as 01, so its importer adds 39. Chapter and verse each fit in 8 bits: the largest chapter number is 150 (Psalms) and the longest verse count is 176 (Psalm 119).

## 3. Files, manifest and header

A TCF release is a directory tree of small binary files, one per column, each with a fixed 32-byte header and a JSON manifest that lists them all with their hashes.

```
tcf/
  release.json            release id, corpora, alignments, hashes
  canon/
    verses.col            canonical verse references (uint32, sorted)
    books.json            book numbers, names, abbreviations
  corpora/<corpus>/
    manifest.json
    form.col  lemma.col  morph.col  sep.col
    vstart.col  vref.col  vmap.col  vmap_idx.col
    strings/form.str  strings/key.str  strings/lemma.str
    form2key.col  key_form_off.col  lemma_xref.col  vlead.col
    post/lemma.pst  post/key.pst
  align/<source>__<target>/
    manifest.json
    g_src_off.col  g_src.col  g_tgt_off.col  g_tgt.col
    src_group.col  tgt_group.col  g_flags.col
```

**Column file header (32 bytes, little-endian)**

| Offset | Size | Field | Value |
| --- | --- | --- | --- |
| 0 | 4 | magic | ASCII `TCF1` |
| 4 | 2 | format major | 1 |
| 6 | 2 | format minor | 0 |
| 8 | 1 | element kind | 1 = uint, 2 = varint stream, 3 = string pool |
| 9 | 1 | element width | 1, 2, 4 or 8 bytes (0 for streams and pools) |
| 10 | 2 | flags | bit 0 = sorted ascending, bit 1 = strictly ascending |
| 12 | 4 | CRC-32 of payload | IEEE polynomial |
| 16 | 8 | element count | uint64 |
| 24 | 8 | payload byte length | uint64 |

The payload starts at byte 32. That keeps every array aligned for 1-, 2-, 4- and 8-byte elements, which JavaScript typed arrays require (a `Uint32Array` view must start at a multiple of 4).

**Corpus manifest (`manifest.json`)** holds:

- `id`, `title`, `language` (`grc`, `hbo`, `arc`, `eng`), `script`, `direction`
- `source`: name, edition, upstream URL, commit hash or version, license, attribution text
- `versification`: the native scheme name and the mapping source used (section 6)
- `counts`: tokens, native verses, forms, keys, lemmas, and tokens per book
- `morph_schema`: the field table from section 4 (name, bit offset, width, value list)
- `files`: for each file, its name, byte size, element count and SHA-256
- `stats`: frequency per morph field value, used by the query planner
- `builder`: tool version and build configuration hash

File names in a deployed release carry a short content hash (`lemma.3f9a2c.col`), so browsers and proxies can cache them forever.

## 4. Per-token columns

Four columns hold one value per token, all indexed by position. A Greek token costs 9 bytes and a Hebrew token 15. The search key has no per-token column: it is looked up from the form through `form2key` (section 5).

| File | Width | Holds | Present in |
| --- | --- | --- | --- |
| `form.col` | uint16 or uint32 | Form ID: the exact printed word | all corpora |
| `lemma.col` | uint16 | Primary lemma ID | Greek, Hebrew |
| `morph.col` | uint32 (Greek), uint64 (Hebrew) | Packed parsing | Greek, Hebrew |
| `sep.col` | uint8 | ID into a table of up to 255 separator strings: everything printed between this token and the next in the same verse (", ", ". ", "· ", maqaf "־", sof pasuq "׃ ", or "" for none) | all corpora |
| `vlead.col` | uint8, one per verse | Separator-table ID for text before a verse's first token (an opening quote) | all corpora |

A verse renders as `vlead` + form₀ + sep₀ + form₁ + sep₁ + …, which lets validation rebuild the source text exactly (check C2).

**Morph code rules**

- Each field is an unsigned bit range. Value 0 always means "not applicable", so a noun's tense field is 0.
- A query matches with one mask and one value: `(morph & mask) == value`. Matching several values of one field ("aorist or perfect") is an OR of those compares.
- The manifest's `morph_schema` is the authority. The tables below are the version 1 layouts. Reserved bits must be 0.
- The importer maps each source code letter to a field value through an explicit table and fails the build on any letter not in it.

**Greek layout (32 bits), from MorphGNT part-of-speech and parsing codes**

| Bits | Field | Values (1 = first) |
| --- | --- | --- |
| 0–4 | part of speech | the 13 MorphGNT codes: A-, C-, D-, I-, N-, P-, RA, RD, RI, RP, RR, V-, X- |
| 5–6 | person | 1, 2, 3 |
| 7–9 | tense | P present, I imperfect, F future, A aorist, X perfect, Y pluperfect |
| 10–11 | voice | A active, M middle, P passive |
| 12–14 | mood | I indicative, D imperative, S subjunctive, O optative, N infinitive, P participle |
| 15–17 | case | N, G, D, A, V |
| 18–19 | number | S, P |
| 20–21 | gender | M, F, N |
| 22–23 | degree | C comparative, S superlative |
| 24–31 | reserved | 0 |

**Hebrew and Aramaic layout (64 bits), from OSHB morphology codes**

| Bits | Field | Notes |
| --- | --- | --- |
| 0 | language | 0 Hebrew, 1 Aramaic |
| 1–4 | part of speech | adjective, conjunction, adverb, noun, pronoun, preposition, suffix, particle, verb |
| 5–8 | subtype | noun common/gentilic/proper, particle kind (article, negative, interrogative, …) |
| 9–13 | stem | qal, niphal, piel, pual, hiphil, hophal, hithpael and the rest, plus the Aramaic stems |
| 14–17 | verb form | perfect, sequential perfect, imperfect, sequential imperfect, cohortative, jussive, imperative, participles, infinitives |
| 18–19 | person | 1, 2, 3 |
| 20–21 | gender | masculine, feminine, common, both |
| 22–23 | number | singular, plural, dual |
| 24–25 | state | absolute, construct, determined |
| 26 | prefix: conjunction ו | flag |
| 27 | prefix: article ה | flag |
| 28–30 | prefix: preposition | none, ב, כ, ל, מ |
| 31 | prefix: interrogative ה | flag |
| 32 | prefix: relative ש | flag |
| 33–35 | suffix kind | none, pronominal, directional ה, paragogic נ, paragogic ה |
| 36–41 | suffix person, gender, number | 2 bits each |
| 42–63 | reserved | 0 |

**Hebrew prefixes.** OSHB splits a word such as בְּ/רֵאשִׁית into morphemes with lemmas `b/7225`. TCF keeps the whole word as one token so distances count printed words, takes the last non-prefix lemma as the primary lemma, and records the prefixes as morph flags. A lemma search for ב therefore matches both the standalone preposition and the prefix flag (section 9). The exact field value lists for the Hebrew layout come from the OSHB code tables at build time; see open question Q2.

## 5. String tables and normalization

Forms, keys and lemmas are numbered in sorted order. All forms that share a search key therefore get a contiguous range of IDs, and an accent-insensitive or prefix search becomes a check that a token's form ID falls within a range.

**String pool (`*.str`, element kind 3).** The payload is `count + 1` uint32 byte offsets followed by the UTF-8 bytes. String *i* runs from `offset[i]` to `offset[i+1]`. Every string is NFC and appears once.

**ID assignment**

1. Normalize every form to its search key (rules below).
2. Sort keys by Unicode code point (a fixed, locale-free order) and number them.
3. Sort forms by (key, then the form's own NFC bytes) and number them.
4. Write `form2key.col` (one key ID per form; it never decreases) and `key_form_off.col` (key *k*'s forms are IDs `off[k]` to `off[k+1] − 1`).
5. Number lemmas by sorted normalized lemma, ties broken by NFC bytes.

**What sorted IDs buy**

- `λογος` (no accents) → one key → one form range → `lo ≤ form < hi` per token.
- `λογ*` → binary search on the key pool for the keys starting with λογ → still one contiguous form range.
- Any other form condition (a regex, a vocalized Hebrew match) compiles to a bitset over form IDs. It is at most about 12 KB for 100,000 forms, checked once per token.

**Search-key rules (version 1)**

| Script | Steps, in order |
| --- | --- |
| Greek | NFD → remove combining marks U+0300–U+036F (accents, breathings, diaeresis, iota subscript) → full case fold → final ς to σ → remove elision marks and apostrophes |
| Hebrew, Aramaic | NFD → remove cantillation U+0591–U+05AF → remove points U+05B0–U+05BD, U+05BF, U+05C1–U+05C2, U+05C4–U+05C5, U+05C7 → final letters ך ם ן ף ץ to כ מ נ פ צ → remove maqaf, paseq and sof pasuq |
| English | NFKC → full case fold → curly apostrophes to ' → remove leading and trailing punctuation |

Hebrew keys are consonantal. Searching with vowels uses the exact form (`=` in section 9) or a vowels-only level built as a form bitset (cantillation stripped, points kept).

**Lemma cross-reference (`lemma_xref.col`).** Maps each lemma ID to an ID in `strings/xref.str`, which holds extended Strong's numbers (`G4100`, `H7225`). That is the link to the STEPBible lexicon data. A lemma with no number maps to 0xFFFF, and the build reports the count (check A6).

## 6. Verse map and versification

Each corpus keeps its own native verse numbering and maps every native verse into one shared canonical verse space, which uses English (KJV-style) numbering. All cross-version work goes through that map.

**Canonical space (`canon/verses.col`)**

- One packed reference per canonical verse, sorted, so a canonical verse ID is its index.
- Covers the 66 books, including verses that some critical texts omit (Matthew 17:21, Acts 8:37), so that every version has somewhere to land.
- Allows verse 0 for Psalm superscriptions. English Bibles leave the title unnumbered, but Hebrew counts it as verse 1 or 1–2.
- The authority for English numbering and its differences is STEPBible's TVTMS data ([STEPBible-Data](https://github.com/STEPBible/STEPBible-Data), CC BY 4.0).

**Per-corpus verse files**

| File | One entry per | Holds |
| --- | --- | --- |
| `vstart.col` | native verse, plus a final sentinel | Position of the verse's first token. The sentinel equals N. |
| `vref.col` | native verse | Packed native reference (`book << 24 \| chapter << 16 \| verse << 8 \| part`) |
| `vmap_idx.col` | native verse, plus a sentinel | Offset into `vmap.col` |
| `vmap.col` | mapping entry | Canonical verse ID in the low 24 bits; bit 31 set if the native verse covers only part of it |

- Token → native verse is a binary search on `vstart` (13 steps for 8,000 verses).
- Native verse *v* → canonical verses: `vmap[vmap_idx[v] … vmap_idx[v+1] − 1]`. Usually one entry; a native verse that spans two canonical verses has two.
- Canonical → native is inverted from `vmap` when the corpus loads. It is about 31,000 entries, a few milliseconds of work.
- A canonical verse a corpus lacks (Acts 8:37 in SBLGNT) has no native verse. That is a valid state, not an error.
- Verse mapping is whole-verse. Where a boundary falls mid-verse, both canonical verses are marked partial. Word-exact correspondence comes only from alignments (section 8).

**Required mapping cases** (check D4 confirms each one against TVTMS before release)

| Corpus | Native | Canonical | Kind |
| --- | --- | --- | --- |
| wlc | Malachi 3:19–24 | Malachi 4:1–6 | renumbered |
| wlc | Joel 3:1–5 | Joel 2:28–32 | renumbered |
| wlc | Psalm 51:1–2 | Psalm 51:0 (title) | superscription |
| wlc | Psalm 51:3 | Psalm 51:1 | offset by title |
| sblgnt | 3 John 1:15 | 3 John 1:14 | partial (KJV joins it to v14) |
| sblgnt | (none) | Matthew 17:21, Acts 8:37 | canonical verse absent |

## 7. Posting lists

A posting list holds every position of one lemma or search key, so a rare word costs time in proportion to its hits, not to the corpus size. In the prototype, the lemma postings for the whole Greek NT took 195 KB.

**Files.** `post/lemma.pst` has one list per lemma ID. `post/key.pst` has one list per search key, in every corpus, English included. Morphology has no postings: a morph condition is a scan or a check on candidates.

**Layout (element kind 2)**

| Part | Entry | Contents |
| --- | --- | --- |
| Directory | 12 bytes per term | uint32 data offset, uint32 occurrence count, uint32 skip-table offset (0xFFFFFFFF if none) |
| Data | per term | Positions in ascending order. The first is absolute; each later one is the gap from the previous. Each value is an unsigned LEB128 varint. |
| Skip table | per term with 256 or more occurrences | After every 128th position: (uint32 absolute position, uint32 byte offset of the next varint) |

**Rules**

- Positions within a list are strictly ascending, so gaps are always at least 1.
- Each term's occurrence count equals that term's count in the token column. Check B6 compares them exactly.
- Intersecting two lists uses galloping search: the skip table jumps whole 128-entry blocks, then varints are decoded only inside the block that might hold the match.
- A prefix or accent-insensitive search either merges the lists of the keys in its range or scans `form.col` with the range check, whichever the planner estimates is cheaper (section 9).

## 8. Cross-version linking

Versions link at two levels. Verse-level links run through the canonical verse space and work for any pair of corpora. Word-level links run through alignment files built from Clear-Bible's manually corrected alignments, which cover the BSB against both SBLGNT and the Hebrew OT.

&#91;embedded content: cross-version links · verse level and word level\]

Verse-level links work for any pair of corpora. Word-level links exist only where an alignment file does; the excerpt shows the real John 1:1 groups.

### 8.1 Verse level: canonical verse sets

A query on one corpus yields positions, then native verses (`vstart`), then canonical verse IDs (`vmap`). The result is a bitset of about 31,100 bits, roughly 3.9 KB. Bitsets from different corpora combine with AND, OR and NOT in microseconds.

Example: `sblgnt:(@πιστεύω >2 @εἰς) AND bsb:"believe in"` gives the verses where the Greek has πιστεύω followed within 2 words by εἰς and the BSB says "believe in". Swap AND for AND NOT and you get the verses where the BSB renders that construction some other way.

### 8.2 Word level: link groups

**Source data.** The [Clear-Bible Alignments](https://github.com/Clear-Bible/Alignments) repository (data CC BY 4.0) has `SBLGNT-BSB-manual` and `WLCM-BSB-manual`. Each record links a set of source word IDs (`n40001001001` = book 40, chapter 1, verse 1, word 1) to a set of BSB word IDs. The BSB word table also records each English word's `source_verse`, which gives an independent versification check (D3).

**Measured for SBLGNT–BSB** (from the repository as cloned on 2026-11-28)

| Measure | Value |
| --- | --- |
| Link groups (records) | 115,008 |
| Greek words aligned | 122,439 |
| English words aligned | 171,172 |
| BSB NT entries in the target table (171,894 words plus 29,242 punctuation marks) | 201,136 |
| Aligned Greek IDs that match a MorphGNT token by verse and word number | 122,287 |
| Aligned Greek IDs with no MorphGNT match | 152 (to resolve in check E2) |
| MorphGNT tokens with an alignment | 88.9% |
| Groups that are 1 Greek : 1 English | 75,546 (66%) |
| 1 Greek : 2 English | 23,697 |
| 1 Greek : 3 or more English | 10,101 |

**Files (`align/<source>__<target>/`)**, all uint32 unless noted:

| File | One entry per | Holds |
| --- | --- | --- |
| `g_src_off.col`, `g_src.col` | group (+ sentinel) / link | Source positions in each group, ascending |
| `g_tgt_off.col`, `g_tgt.col` | group (+ sentinel) / link | Target positions in each group, ascending |
| `src_group.col` | source token | Group ID, or 0xFFFFFFFF if unaligned |
| `tgt_group.col` | target token | Group ID, or 0xFFFFFFFF |
| `g_flags.col` (uint8) | group | bit 0 manual, bit 1 crosses a canonical-verse boundary, bit 2 merged on import |

Each token belongs to at most one group. In the SBLGNT–BSB data no word appears in two records (checked on 2026-11-28). If a future release does that, the importer merges those records into one group and sets bit 2. Estimated size for SBLGNT–BSB: about 3.3 MB.

**Hebrew.** WLCM IDs carry a morpheme digit at the end: `o010010010011` and `o010010010012` are the two parts of Genesis 1:1, word 1 (ב and ראשית). TCF tokens are words (section 4), so the importer drops that digit and merges records that touch the same word. In Genesis 1:1 nothing is lost: one record already links both parts to "In the beginning". Where a word's prefix and stem link to different English words, version 1 keeps only the combined group (open question Q3).

### 8.3 What the links make possible

| Operation | How it runs |
| --- | --- |
| Interlinear and parallel display | For each Greek token in the verse: `src_group` → group → `g_tgt` → highlight those English words |
| How the BSB translates ἀγάπη | Lemma postings → groups → target tokens → their search keys → count per English rendering, each with its verse list |
| Which Greek lemmas lie behind "love" | Key postings in `bsb` → `tgt_group` → source tokens → count per lemma |
| Where λόγος is not rendered "word" | Lemma hits whose group contains no target with key "word" |
| Words the translation leaves unrendered | Source tokens with no group, filtered by morph or lemma |
| Click a word in either text, see its partner | One column read and one group lookup |

## 9. Query model and execution

A query is a tree of token conditions combined by word distance inside a verse, then by verse sets within and across corpora. Every query compiles to integer compares on columns, so the engine never touches strings while it runs.

### 9.1 Syntax (version 1)

**Token conditions**

| Write | Matches | Compiles to |
| --- | --- | --- |
| `λογος` | any form with this search key (accents and case ignored) | form ID range |
| `=λόγου` | exactly this printed form | one form ID |
| `λογ*` | keys starting with λογ | form ID range |
| `@λέγω` | this lemma | lemma ID (Hebrew prefix lemmas also match their prefix flag) |
| `@G3004`, `@H7225` | lemma by Strong's number | lemma IDs through `lemma_xref` |
| `[tense=A mood=P]` | morphology; field names and codes from the schema | mask and value |
| `[tense=A\|X]`, `[mood!=P]` | several values; negation | OR of compares; inverted compare |
| `@λύω[tense=A mood=P]` | lemma and morphology together | AND of both |
| `*` | any token | always true |

**Combining**

| Write | Meaning |
| --- | --- |
| `"@ἐν @ἀρχή"` | phrase: consecutive tokens, in order |
| `A >n B` | B follows A within n tokens (`>1` = immediately) |
| `A ~n B` | B within n tokens of A, either side, at a different position |
| `A B` | both occur in the same verse |
| `A \| B`, `-A`, `( )` | either; verse does not contain A; grouping |
| `in:Rom-Gal`, `in:Rom.8` | limit to a book range or a chapter |
| `scope:chapter` | let `A B`, `>n` and `~n` work across verses within a chapter |
| `sblgnt:( … )` | run the clause on one corpus (the default comes from the client) |
| `AND`, `OR`, `AND NOT` | combine clauses from any corpora by canonical verse |
| `sblgnt:@λόγος => bsb:word` | Greek hits whose aligned English includes the key "word"; `=>!` for none |

**Reports** (results are tables, not verse lists): `render(sblgnt:@ἀγάπη, bsb)` gives the translation profile and `source(bsb:love, sblgnt)` gives the lemmas behind an English word (section 8.3).

### 9.2 Rules

- Distances count tokens in one corpus. Hebrew counts printed words, so prefixes add nothing.
- Distance conditions never cross a verse boundary unless `scope:` is wider.
- Results come back in canonical order, each with its native reference, canonical reference and the positions to highlight.
- Each query returns at most 20,000 hits, plus the exact total count. A query that exceeds 250 ms returns what it has with `partial: true`.
- Unknown lemmas, forms or morph codes are errors. The error lists the five nearest keys.

### 9.3 Execution

1. **Parse and resolve.** Turn every name into IDs before running: lemma strings into lemma IDs, keys into form ranges, morph patterns into (mask, value) pairs.
2. **Estimate.** A lemma or key estimate is its posting count. A morph estimate is the product of field-value frequencies from `manifest.stats`.
3. **Choose the driver.** Use the condition with the smallest estimate that has postings. If none has postings, or the smallest estimate is over N / 8, scan the column instead. A scan of 137,554 Greek tokens took about 1 ms in the prototype.
4. **Verify.** For each candidate position, check the remaining conditions by reading their columns at that position.
5. **Distance.** For `A >n B`, read up to n positions after each A hit, stopping at the verse end. When both sides have postings, merge the two sorted lists instead.
6. **Verse sets.** Within a corpus, sorted native verse arrays. Across corpora, canonical bitsets (section 8.1).
7. **Alignment conditions.** Read `src_group` at each hit, then that group's targets, then check the target condition on each.

## 10. Build pipeline

A Python builder turns pinned upstream sources into an intermediate token TSV, then into binary columns, and refuses to publish unless every check in section 13 passes. The TSV is the contract between importers and writer. It is also what the round-trip check compares against.

**Version 1 sources**

| Corpus | Source | Text | Tags |
| --- | --- | --- | --- |
| `sblgnt` | [MorphGNT sblgnt](https://github.com/morphgnt/sblgnt) | SBLGNT license (Q1) | parsing and lemmas CC BY-SA |
| `wlc` | [OSHB morphhb](https://github.com/openscriptures/morphhb) | Westminster Leningrad Codex, public domain | lemmas and morphology CC BY 4.0 |
| `bsb` | BSB word tables in [Clear-Bible Alignments](https://github.com/Clear-Bible/Alignments) | public domain | none |
| alignments | Clear-Bible `SBLGNT-BSB-manual`, `WLCM-BSB-manual` | — | CC BY 4.0 |
| versification, Strong's | [STEPBible-Data](https://github.com/STEPBible/STEPBible-Data) TVTMS, TAGNT, TAHOT | — | CC BY 4.0 |

The BSB comes from the alignment repository's own word table, not a separate download, so its word IDs match the alignments exactly.

**Token TSV (one row per token, UTF-8, NFC)**

`corpus · position · native_ref · word_no · source_id · form · sep · lemma · prefix_lemmas · xref · morph_src · <one column per morph field>`

A second TSV holds one row per native verse: `native_ref · vlead · canonical_refs · partial`.

**Steps**

1. **Fetch.** Download each source at the commit or version pinned in `sources.lock`, and record its SHA-256.
2. **Import.** A per-source importer writes the token and verse TSVs. Importers do all source-specific work (book renumbering, Hebrew morpheme merging, folding BSB punctuation entries into separators, code-letter tables) and nothing else.
3. **Check sources.** Run group A checks on the TSVs.
4. **Assign IDs.** Normalize, sort and number keys, forms and lemmas (section 5), then write the string pools.
5. **Write columns.** Write `form`, `lemma`, `morph`, `sep`, `vstart`, `vref` and `vlead` with headers and CRCs.
6. **Build postings.** Write lemma and key lists with skip tables.
7. **Map verses.** Build `canon/verses.col` and each corpus's `vmap` from TVTMS.
8. **Build alignments.** Map source and target IDs to positions, merge groups that share a word, then write the group files.
9. **Write manifests.** Counts, schema, stats, file sizes and SHA-256 hashes.
10. **Validate.** Run groups B through I. Any failure stops the build.
11. **Publish.** Copy to a release directory with content-hashed names and write `release.json`. Releases are never modified afterwards.

## 11. Runtime and resource budget

Version 1 runs one TypeScript reader library in both the Node server and the browser. The whole release is an estimated 27 MB, and alignments are almost half of it.

**Size budget** (token counts measured from the sources on 2026-11-28; bytes estimated)

| Part | Tokens or records | Estimated size |
| --- | --- | --- |
| `sblgnt` | 137,554 tokens | 2.3 MB |
| `wlc` | 306,785 words; 111,948 distinct pointed forms, so `form.col` is uint32 | 8.5 MB |
| `bsb` | 726,712 words (171,894 NT + 554,818 OT), after 116,365 punctuation entries are folded into separators | 3.8 MB |
| `sblgnt__bsb` | 115,008 groups | 3.3 MB |
| `wlc__bsb` | 270,398 groups; 286,641 Hebrew words aligned | 9.0 MB |
| canon | about 31,100 verses | 0.1 MB |
| **Total** |  | **about 27 MB** |

Check H4 replaces these estimates with real sizes on every build. If alignments outgrow the budget, version 2 can store each group's targets as uint16 offsets from the target verse start, which roughly halves them.

**Loading**

- Each column file becomes one `ArrayBuffer`. The reader checks magic, version and CRC, then creates a typed-array view at byte 32.
- A corpus loads on first use. Within it, `vstart`, `vref` and `form` load first, and `lemma`, `morph`, postings and alignments load the first time a query needs them.
- Data is read-only, so concurrent queries need no locks. For parallel work, Node worker threads can share the buffers.

**Server (1 vCPU, 1 GB VPS)**

- Node has no built-in memory mapping, so files are read into memory: about 28 MB of buffers outside the JavaScript heap. That is the price of sharing one engine with the browser. A Rust or Go reader with true mmap stays an option if RAM ever gets tight (Q5).
- Budget gate H3: total process RSS at or under 150 MB with all corpora loaded.
- HTTP JSON API: `POST /query` (query, default corpus, limit, offset), `GET /verse/{corpus}/{ref}`, `GET /align/{pair}/{ref}`, `GET /release`.

**Browser**

- Files are fetched by content-hashed URL and kept in Cache Storage by a service worker. Since a URL's content never changes, it is cached forever and works offline.
- Serve with brotli compression. Gate H5 records transfer sizes.
- The engine runs in a Web Worker, so the page stays responsive during scans.

## 12. Comparison with SQLite

On the same New Testament data, TCF took 7.9 MB against 32.5 MB for an indexed SQLite database, and it was faster in all eight scenarios. SQLite's slowest query still took only 3.5 ms, far inside the 20 ms target. Speed does not decide between them; download size and engineering effort do.

**Method** (measured 2026-11-28)

- Data: MorphGNT (137,554 tokens), BSB NT (171,894 words, punctuation folded) and the SBLGNT–BSB alignment (114,868 groups with both sides joined).
- SQLite: integer IDs for forms and lemmas, one text column per morph field, 10 indexes (lemma, form, verse, mood + tense, search key, English form, verse and key, alignment in both directions), 4 KB pages, `VACUUM` and `ANALYZE`.
- TCF: the Python and numpy prototype. Posting lists were held decoded in memory, so its single-lookup times are a best case. Compressed lists add a few microseconds each.
- Both ran in one Python process on the build workspace, not the target VPS. Each figure is the median of 30 warm runs.
- Both returned identical results in all eight scenarios.

**Size**

| Store | NT, measured | Whole Bible, scaled estimate |
| --- | --- | --- |
| TCF (sblgnt 3.5 + bsb 1.1 + alignment 3.3) | 7.9 MB | about 27 MB |
| SQLite, tables only | 13.9 MB | about 50 MB |
| SQLite with indexes | 32.5 MB | about 110 MB |

SQLite is 4.1 times larger with the indexes its queries need. The overhead comes from per-row headers, partly filled B-tree pages, and indexes that store each value again next to its row ID.

**Speed** (milliseconds)

| Scenario | Hits | TCF | SQLite |
| --- | --- | --- | --- |
| Lemma πιστεύω | 241 | under 0.01 | 0.04 |
| All aorist participles | 2,274 | 0.03 | 0.34 |
| Accent-insensitive λογος | 58 | under 0.01 | 0.01 |
| πιστεύω within 2 words before εἰς | 43 | 0.02 | 0.16 |
| Aorist participle within 3 words of a genitive noun | 467 | 0.12 | 3.5 |
| Greek construction AND English "believe in" | 14 verses | 0.04 | 0.21 |
| BSB renderings of ἀγάπη | 19 renderings | 0.06 | 0.15 |
| Display John 1:1 | 1 verse | 0.005 | 0.01 |

**What the numbers mean**

- **Server.** Both are fast enough. SQLite is 3 to 30 times slower, but at whole-Bible scale its worst query is likely near 10 ms, under the 20 ms target. On a VPS disk, 110 MB against 27 MB doesn't matter.
- **Browser.** Size matters here. A browser client would download about 110 MB plus a WebAssembly build of SQLite, against about 27 MB for TCF.
- **Effort.** SQLite gives ad hoc SQL, joins and a mature engine for free. Each scenario above took minutes to write in SQL. In TCF, the same features mean writing and testing a query engine (section 9).

**Build order**

1. Build the importers and token TSV (section 10, steps 1–3), which both stores share.
2. Load the TSV into SQLite and serve queries from it. This database is also the SQL oracle for check F2.
3. Build the TCF writer and engine when the browser-only client starts, or when a query class misses the H1 budget on the target VPS.

## 13. Validation

A release ships only if every check below passes. The checks cover the data in four layers (sources, binary structure, round trip, versification and alignment), then query results against two independent oracles, then performance and reproducibility. Every check runs on every build, and the results are recorded in `release.json`.

### 13.1 Data checks

| ID | Check | Pass criterion |
| --- | --- | --- |
| **A — Sources** (on the token TSVs) |  |  |
| A1 | Every source line parses into the TSV | 0 parse errors |
| A2 | Token counts per book and in total | Exactly equal to the counts recorded in `sources.lock` (on 2026-11-28: sblgnt 137,554, wlc 306,785, bsb 726,712 words) |
| A3 | Every source morph code letter is in the importer's table | 0 unknown letters |
| A4 | All strings are valid UTF-8 in NFC | 0 failures |
| A5 | Native references ascend; word numbers run 1, 2, 3 … within each verse | 0 violations |
| A6 | Greek and Hebrew tokens all have a lemma; lemmas without a Strong's number are counted | 0 missing lemmas; the no-Strong's count does not rise from the previous release |
| **B — Binary structure** |  |  |
| B1 | Each header: magic, version, kind, width; payload length = count × width; CRC-32 | All match |
| B2 | Manifest lists every file with the right size and SHA-256, and nothing else is present | Exact match |
| B3 | `form`, `lemma`, `morph`, `sep` have N entries; `vstart` has V + 1, starts at 0, strictly ascends, ends at N; `vref` strictly ascends | All hold |
| B4 | Every ID is below its table size; reserved morph bits are 0; each morph field value is in its schema list | 0 violations |
| B5 | String pools: offsets ascend and end at the byte length; strings are unique; keys are strictly sorted by code point; forms are sorted by (key, bytes); `form2key` never decreases and agrees with `key_form_off` | All hold |
| B6 | Each posting list strictly ascends; each term's count equals its directory count and its count in the column; lemma counts sum to N; every skip entry points at the right position and byte | Exact equality |
| B7 | Every native verse has a canonical entry or is listed under `unmapped` in the manifest; every canonical ID is below C | All hold |
| **C — Round trip** |  |  |
| C1 | The reader decodes every column back into a token TSV | Byte-identical to the build TSV |
| C2 | Each verse rebuilt as `vlead` + forms + separators | Equal to the source verse text after whitespace normalization, for 100% of verses |
| C3 | Each packed morph code unpacked back to the source code string | Equal for 100% of tokens |
| **D — Versification** |  |  |
| D1 | Canonical verses each corpus lacks | Exactly equal to the expected list kept with the tests (for sblgnt it includes Matthew 17:21 and Acts 8:37) |
| D2 | Outside known difference regions, native reference equals canonical reference | 0 differences |
| D3 | For each BSB word, its own canonical verse vs the canonical verse of its `source_verse` (mapped through `wlc` or `sblgnt`) | 0 mismatches outside a reviewed allowlist, each entry with a reason |
| D4 | Every case in the section 6 table | All pass, each confirmed against TVTMS |
| **E — Alignment** |  |  |
| E1 | Every group has at least one source and one target, and every position is in range | 0 violations |
| E2 | Every source ID in the alignment data maps to a TCF token, and the token's search key equals the key of that word's text in the source edition | 0 unmapped (on 2026-11-28: 152 SBLGNT IDs to resolve) or each in a reviewed allowlist |
| E3 | `src_group` and `tgt_group` are exact inverses of the group lists; no token is in two groups | Exact |
| E4 | Share of source tokens aligned | No lower than baseline minus 0.5 points (SBLGNT–BSB baseline 88.9%) |
| E5 | Groups flagged as crossing a canonical verse boundary | Flag count equals a fresh recount |

### 13.2 Query correctness

The engine's results are checked against two oracles that share none of its code: a brute-force Python evaluator over the token TSV, and SQL over the same TSV loaded into SQLite. Neither uses IDs, postings or bitsets, so a bug in the format or the planner shows up as a disagreement.

| ID | Check | Pass criterion |
| --- | --- | --- |
| F1 | Golden and regression queries: engine vs the brute-force oracle | Identical hit positions |
| F2 | Golden queries: engine vs SQL in SQLite | Identical hit positions (three-way agreement) |
| F3 | 10,000 random queries per build, generated from the grammar (lemmas, forms, morph patterns, distances 1–5, NOT, scopes, cross-corpus, alignment), engine vs brute-force oracle, using property-based testing (Hypothesis) | 0 differences. Any failure is shrunk to a minimal query and saved as a regression test. |
| F4 | Golden counts (table below) | Equal to the stored count. A count changes only with a reviewed source update. |
| F5 | Edge cases (list below) | All pass |
| F6 | Reports: `render(sblgnt:@ἀγάπη, bsb)` totals, unaligned bucket included | Sum equals the lemma's token count (116) |

**Golden queries.** The baseline values were computed from MorphGNT on 2026-11-28 by the prototype. Each must be confirmed by both oracles at the first build and by reading 20 random hits by hand. The single-lemma counts agree with commonly cited NT frequencies, which is an external sanity check.

| Query | Baseline count |
| --- | --- |
| `sblgnt:[tense=A mood=P]` | 2,274 tokens |
| `sblgnt:@πιστεύω` | 241 tokens in 217 verses |
| `sblgnt:@λόγος` | 330 tokens |
| `sblgnt:@ἀγαπάω` | 143 tokens |
| `sblgnt:@ἀγάπη` | 116 tokens |
| `sblgnt:@πιστεύω >2 @εἰς` | 43 hits |
| `sblgnt:[tense=A mood=P] ~3 [pos=N- case=G]` | 467 hits |
| Hebrew, English and cross-corpus queries | Set at first build from both oracles |

The last Greek row shows why verse boundaries need a test: without the same-verse rule the prototype counted 610 hits, 143 of them across verse breaks.

**Edge cases (F5)**

- A match on the first and last token of a corpus, and of a verse.
- `A >n B` where B lies just past the verse end must not match.
- `λογος` matches λόγος and Λόγος but not λόγου; `=λόγος` matches only the exact form.
- Final ς and medial σ search the same; Hebrew final letters match their medial forms.
- `@ב` matches both the standalone preposition and the prefix flag.
- `-A` excludes whole verses, not single tokens.
- A cross-corpus query that hits a canonical verse one corpus lacks (Acts 8:37) does not error and does not match through that corpus.
- An unknown lemma returns an error with suggestions. An empty result returns 0, not an error.
- A query over the 20,000-hit cap returns 20,000 hits and the exact total.

### 13.3 Implementations, performance and reproducibility

| ID | Check | Pass criterion |
| --- | --- | --- |
| **G — Implementation agreement** |  |  |
| G1 | Python decoder vs TypeScript reader, each writing the token TSV | Identical SHA-256 |
| G2 | Engine in Node vs in headless Chromium, Firefox and WebKit (Playwright), golden and random sets | Identical results |
| G3 | Typed-array views open on every column in each browser (alignment and length) | No errors |
| **H — Performance and resources** (on the target VPS or an equal VM, warm) |  |  |
| H1 | 50-query benchmark: single lemma, morph-only scan, phrase, proximity, cross-corpus, alignment, reports | p50 ≤ 5 ms, p95 ≤ 20 ms, max ≤ 100 ms |
| H2 | Cold start to first answered query, all corpora | ≤ 1.5 s |
| H3 | Process RSS with all corpora loaded | ≤ 150 MB |
| H4 | Size of each part vs the section 11 budget | Each ≤ budget + 10%; total ≤ 30 MB |
| H5 | Browser, cold cache, 10 Mbps throttle: first Greek NT query; transfer sizes recorded | ≤ 2 s |
| H6 | Each benchmark query vs the previous release | No query more than 25% slower |
| **I — Reproducibility** |  |  |
| I1 | Two builds from the same `sources.lock` | Byte-identical files |
| I2 | Source hashes checked before building | All match the lock |
| I3 | Publishing to an existing release id | Refused |

### 13.4 Release checklist

- [ ] Groups A–I all pass, and the results are written to `release.json` (check id, result, counts, time).
- [ ] 20 random verses per corpus compared by eye: TCF rendering vs the source edition.
- [ ] 20 random alignment groups checked in the interlinear view.
- [ ] Any allowlist entries added since the last release are reviewed and each has a reason.
- [ ] Golden counts are unchanged, or each change is explained by a source update.
- [ ] Attribution text for every source appears in `release.json` and in the client's about screen.

## 14. Licensing, format versions and open questions

**Licensing.** Every version 1 source is open, so a release can run on your VPS and be shared, as long as the attribution travels with it.

- OSHB lemmas and morphology, STEPBible data and Clear-Bible alignments are CC BY 4.0. Each needs its credit line in `release.json` and the client's about screen.
- MorphGNT parsing is CC BY-SA. The `sblgnt` corpus files are a derivative work, so they are shared under CC BY-SA too.
- The WLC text and the BSB are public domain.
- A licensed text you own (an English version, a critical edition) can be built as a corpus flagged `"private": true`. The server serves private corpora only to localhost or an authenticated owner. Releases never include BibleWorks data.

**Format versions**

- The magic `TCF1` plus major and minor fields version every file.
- A minor bump adds optional files or flags. Older readers ignore files they don't know.
- A major bump changes the layout of an existing file. Readers refuse a major version they don't know.
- The morph schema has its own `schema_id` in the manifest. Queries name fields, not bit positions, so saved queries survive a schema change unless a field is removed.

**Open questions**

- [ ] **Q1** SBLGNT text license: MorphGNT's README points to the SBLGNT EULA, while Clear-Bible's alignment metadata lists CC BY 4.0. Confirm at sblgnt.com before sharing a release.
- [ ] **Q2** Final Hebrew and Aramaic field value lists, taken from the OSHB code tables.
- [ ] **Q3** Hebrew alignment precision: keep word-level groups (version 1) or add morpheme offsets within a token (version 2).
- [ ] **Q4** Ketiv and qere: which reading is the token, and how the other is stored and searched.
- [ ] **Q5** Server: Node with shared engine and files in RAM (version 1), or Rust/Go with true mmap.
- [ ] **Q6** Strong's numbers for MorphGNT lemmas: from STEPBible TAGNT or from Clear-Bible MACULA (confirm MACULA's license).
- [ ] **Q7** Further corpora: the LXX and other public-domain English versions, verse-level only until aligned.
- [ ] **Q8** Textual variants: TAGNT marks words by edition. Out of scope for version 1.

**Sources**

- [MorphGNT sblgnt](https://github.com/morphgnt/sblgnt): column format and licenses
- [OpenScriptures morphhb](https://github.com/openscriptures/morphhb): WLC text and OSHB tags
- [Clear-Bible Alignments](https://github.com/Clear-Bible/Alignments): SBLGNT–BSB and WLCM–BSB alignments, BSB word tables
- [STEPBible-Data](https://github.com/STEPBible/STEPBible-Data): TVTMS, TAGNT, TAHOT
- Measured figures come from those repositories as cloned on 2026-11-28.
