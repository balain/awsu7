# Interlinear display and NAS95 alignment specification

Add an optional original-first interlinear to Scripture Reader. Each word can show four lines in order: original form, lemma, grammatical information, and English word or phrase. The first release uses the existing English glosses. NAS95 mode uses reviewed word alignments to show the translation’s actual wording. Both run on SQLite and use the existing passage reader.

## Display and interaction

- Add an **Interlinear** toggle alongside the original-language controls. The toggle starts off and persists per browser. When original text is shown, enabling it replaces each plain original-language line with interlinear word groups. Keep the full NAS95 verse above. Old Testament verses have separate Hebrew and LXX lines, and New Testament verses have the GNT line.
- Show the original form first, followed by the lemma, grammar, and English. Give grammar one compact line showing the abbreviated grammatical form (such as part of speech, stem, person, tense, voice, mood, case, number, gender, and degree), and show the full grammatical description in a tooltip on hover. Omit the grammar line when the source gives no usable information. Use the reader’s language fonts and preserve Hebrew right-to-left reading order. Keep each word and its annotations together when wrapping. Grammar and English read left to right. Preserve punctuation as part of the original display. Transliteration is excluded from the interlinear view.
- The original form remains a keyboard-accessible word-details button. Its accessible name includes the displayed form, and its description includes the available lemma, grammar, and English. When a lemma or gloss is missing, use an em dash and an accessible explanation. Keep word details and occurrence lookup available from search results.
- Label the English line by mode at the edition heading, **Gloss** or **NAS95**. Offer the **English line** selector when the NAS95 alignment is installed. Gloss mode uses the token’s stored English gloss, after any reviewed correction. For a reviewed NAS95 link, show the exact NAS95 word or phrase beneath its source anchor. If that group includes multiple source words, render the phrase once beneath the first source member in reading order and show a shared group marker under the other members. Focusing the anchor or a marker highlights the source members and their NAS95 spans in the full verse. Each original word keeps its own lemma.
- Render consecutive NAS95 target words as one slice of the verse, including internal punctuation and whitespace. Separate spans with an ellipsis when they skip a word or cross a verse boundary. When a source word belongs to separate reviewed groups, keep the groups distinguishable on its English row and highlight only the focused group. For an unlinked word in NAS95 mode, distinguish **Unreviewed** from **No direct equivalent** when the data explicitly records that judgment. An unavailable edition or passage can offer Gloss mode with that label. Keep LXX in Gloss mode until it has its own reviewed NAS95 links.

## Existing resources

| Resource | Use |
| --- | --- |
| `verses` with `translation = 'NASB'` | The current project’s NASB 1995 text. `NAS95` is the edition identifier for new features and artifacts. Use the exact stored text for rendering, target tokenization, and span offsets. |
| `tokens` for `WLC`, `LXX`, and `GNT` | Ordered source forms, lemmas, glosses, morphology, Strong’s IDs, and native references where available. Preserve the stored canonical coordinates. The viewer uses the display form, lemma, morphology, and gloss. Other token fields remain available in the word panel. [Token lookup](../word-details.js) |
| `book_meta`, `versification_map`, and canonical fields on `tokens` | Use the reader’s shared verse IDs. Preserve the native reference for reconciliation and audit. LXX already maps into the reader’s verse space, including LXX Psalm 50:1 at reader Psalm 51:1. [SQLite contract](app-spec.md#sqlite-contract) |
| `lex_brief`, `study_entries`, and related lexicon tables | Keep dictionary entries available on demand. Use them and pinned upstream tags for review of source annotations. Preserve token-level Strong’s IDs when a lemma has several IDs. |
| `macula_equivalents` and its metadata | A supplemental source of candidate WLC–LXX lexical correspondences. The metadata records how candidates were validated and distinguishes matched, ambiguous, and unresolved rows. These links may support a separate Hebrew–LXX comparison with their provenance visible. |
| Clear.Bible `SBLGNT-BSB-manual`, `WLCM-BSB-manual`, and their source and target token tables | Use the reviewed original-to-BSB groups as the starting links for NAS95 candidates. Import `data/sources/SBLGNT.tsv`, `data/sources/WLCM.tsv`, and the matching `nt_BSB.tsv` and `ot_BSB.tsv` from the same pinned release. [BSB alignment files](https://github.com/Clear-Bible/Alignments/tree/main/data/eng/alignments/BSB), [BSB word inventories](https://github.com/Clear-Bible/Alignments/tree/main/data/eng/targets/BSB) |

## New resources and how to generate them

| Resource | Generation |
| --- | --- |
| Display word map | For each installed corpus and verse, align the original display words with the ordered tagged tokens using the app’s existing word resolver and token order. Record display form, lemma, and start/end offsets in the original line. Unmatched displayed words keep their display form and empty annotations. Generate it on demand per chapter first and materialize it in a sidecar if profiling calls for it. |
| Grammar labels | Use the installed WLC descriptions and decode the recognized LXX and GNT tags into readable grammatical attributes. List only attributes available for the word. For GNT, use an unambiguous lexical part of speech when an accent-sensitive lemma and its Strong’s entry agree. The raw tags remain available in word details. [MorphGNT parsing codes](https://github.com/morphgnt/sblgnt#parsing-code) |
| Gloss and lemma corrections | Maintain a versioned, reviewable override file keyed to stable source identity and the expected old value. Start with verified discrepancies. The installed GNT tags for `ἦν` in John 1:1 have lemma `εἰμί` but the lexical ID and gloss for `εἶμι` (“to come”). Check the intended upstream lemma and its dictionary entry before accepting a correction. Apply an approved override consistently across the reader and word details. |
| NAS95 token inventory | Read exact `NASB` verse strings locally. Assign ordinal IDs by canonical verse and record zero-based half-open UTF-16 spans for each word. Specify and version the tokenizer. Preserve case, accents, punctuation, and bracketed wording in display. Normalize only candidate matching keys. Include hashes of the exact verse records and the tokenizer version. |
| Original source ID crosswalk | Match Clear.Bible WLCM and SBLGNT IDs to the installed WLC and GNT tokens with the procedure below. Retain all source morpheme IDs where several fall within one installed Hebrew word. Persist confirmed and unresolved entries with reason codes. |
| BSB to NAS95 candidate map and reviewer decisions | Generate proposed token-to-token links per verse from the pinned BSB inventory and exact NAS95 inventory. Record stable candidate IDs, rule, competing links, and upstream group. Store approvals, edits, and explicit non-equivalence separately so a rebuild can replay them. |
| `nas95-alignments.v1.jsonl`, manifest, and SQLite runtime index | Export reviewed groups and documented no-equivalent decisions. Record data and format versions, source and target hashes, contributor attribution, build revision, and coverage by corpus and book. Derive a read-only SQLite sidecar indexed in both directions for display and future word-level search. |

## Generate NAS95 alignment candidates

### Source IDs and text identity

Pin the Clear.Bible release, its `SBLGNT` and `WLCM` token inventories, its BSB word inventory and corresponding alignment groups, and the deployed database. Record revisions, checksums, and versification rules in a build manifest. Fingerprint the NAS95 verses by hashing a versioned UTF-8 serialization of `[bookId, chapter, verse, text]`, in canonical order. A release can use its spans only against that same text fingerprint.

Map each Clear.Bible original ID to the installed source word using its native reference and position, then verify the surface and available lemma or source identifier. Resolve edition differences as independent changes in the original, even where BSB and NAS95 wording happens to agree. Use the existing canonical coordinates only after verifying the native reference. Where `WLCM` splits morphemes within one installed WLC word, retain the morpheme IDs and associate their reviewed link groups with the containing word. Where a source variant, split, or ambiguous repeated word prevents resolution, retain the issue for review. Avoid matching absolute positions through an edition substitution.

### Use BSB as the intermediate edition

1. **Pair verses.** Map the upstream BSB verses and installed NAS95 verses into the reader’s canonical space. Compare local text in a shared verse or an explicitly reviewed split or merged span. Record missing and variant verses for review.
2. **Tokenize both English editions.** Use the upstream BSB word IDs and text as supplied. For NAS95, a word starts with a Unicode letter or number and continues through letters, numbers, combining marks, and internal straight or curly apostrophes. Whitespace, hyphens, brackets, and other punctuation split words and remain in the display. Keep offsets in the exact stored string before normalization. For matching keys use NFKC, Unicode case folding, and curly-to-straight apostrophe folding. Keep split or joined candidates available for review when the two tokenizers disagree.
3. **Find BSB-to-NAS95 candidates.** Map identical verses by verified sequence. For changed verses, align exact normalized runs and distinctive multiword anchors with a sequence diff. Preserve alternatives when a word repeats. Use unique phrase matches to propose moved spans, including discontiguous ones. A changed translation, ambiguous function word, missing word, or plausible synonym belongs in the review queue unless a reviewer confirms the target link. BibleAquifer’s target-ID reconciliation provides an implementation reference for sequence differences and tokenization changes. [BibleAquifer alignment tools](https://github.com/BibleAquifer/text-align)
4. **Project whole groups.** For each original-to-BSB group, resolve its original members into installed tokens and project each BSB member onto candidate NAS95 tokens. Emit a candidate with ordered source and target sets when every member is accounted for. Keep one-to-many, many-to-one, and many-to-many groups as groups. Record partial candidates and conflicts with reasons. Shared source or target IDs alone do not turn distinct groups into one translation claim.
5. **Review against the original and NAS95.** Show the original token with lemma, the BSB group, the whole NAS95 verse, and proposed highlighted words. A reviewer can approve or edit the group, record that a source token has no direct NAS95 equivalent, or leave it unresolved. Where the BSB link cannot be projected, review the original and NAS95 directly. The first release serves reviewed groups. Retain candidate provenance, including the upstream group and projection rule, on approved records.

For example, a Clear.Bible group linking two source words to the BSB phrase `word A word B` can seed a NAS95 link when the corresponding phrase is found uniquely at new positions. If NAS95 expresses that meaning with a single different word, the BSB group tells the reviewer which source words to inspect. The reviewer confirms the actual NAS95 word against the original.

### Alignment file and SQLite index

The exchange artifact is UTF-8 JSON Lines with one reviewed group per line. Use stable source member identities and target IDs tied to each pinned text. A source member records its corpus, native and canonical reference, token ordinal, and upstream IDs. A target member records its edition, canonical reference, token ordinal, and UTF-16 span. Group records also include their relation, review decision, and provenance. A reviewed `no_direct_equivalent` record has source members and an empty target set. Keep unreviewed candidates and unresolved notes in the build and review artifacts.

```typescript
type Ref = [bookId: number, chapter: number, verse: number]
type AlignmentGroup = {
  id: string
  relation: 'translation' | 'no_direct_equivalent'
  source: {
    corpus: 'WLC' | 'GNT'
    canonicalRef: Ref
    nativeRef: Ref | null
    nativePart: string | null
    wordNum: number
    upstreamIds: string[]
  }[]
  target: {
    edition: 'NAS95'
    canonicalRef: Ref
    wordNum: number
    start: number
    end: number
  }[]
  provenance: {
    method: 'bsb_projection' | 'direct_review'
    clearBibleGroupIds: string[]
    reviewId: string
  }
}
```

`wordNum` is one-based. On the source it identifies the installed position within the canonical verse for that corpus. On the target it identifies the NAS95 tokenizer’s position within the canonical verse. Offsets are zero-based UTF-16 code units in that exact NAS95 verse. Store the format version, text fingerprints, tokenizer version, and file hash in `nas95-alignments.manifest.json`.

Materialize `alignment_groups`, `alignment_source_members`, and `alignment_target_members` in a SQLite sidecar. Index source corpus and verse position, target edition and verse position, and group ID. Resolve transient SQLite token row IDs at import time from the stable identities. Reject mismatched fingerprints and invalid or duplicate members. Enforce source and target token order in the serialized groups and keep every declared split or cross-verse group with its reviewed references. Persist the source and target versions in the sidecar so the same index can later power queries such as “which reviewed NAS95 words translate this lemma?”

Publish only a deterministic release package from the pinned inputs and reviewed decisions. Keep attribution with the derived Clear.Bible data. Use the local NAS95 source within its applicable terms, and confirm permission for the intended full-corpus storage, deployment, and distribution of text or derived artifacts. The publisher’s ordinary quotation allowance has an electronic retrieval limit. The proposed export carries identifiers and spans and resolves wording at runtime. Keep NAS95 text and candidate material in the authorized environment and confirm separate permission before any third-party or model processing. [Lockman NASB permissions](https://www.lockman.org/permission-to-quote-copyright-trademark-information/), [Clear.Bible data licensing](https://github.com/Clear-Bible/Alignments#alignments)

## API and caching

Add `GET /api/interlinear/{corpus}/{bookId}/{chapter}?english=gloss|nas95`. Default to `gloss`. Load by chapter when the interlinear is enabled, and reuse the result for all displayed verses from that chapter. Return canonical verse numbers and ordered display words with surface, nullable lemma and grammar, existing word-details offset, and the English line with its status. For NAS95 supply reviewed group IDs, source member positions, and exact target spans, with the text fingerprint and release ID needed to check them. Verify offsets against the same chapter text used by the browser. A partial chapter response identifies missing coverage and continues to display the available words. Return a clear unavailable state for a missing alignment sidecar.

Use the current chapter and occurrence responses for normal reading. Keep interlinear data in a separate in-memory cache keyed by corpus, chapter, English mode, and release fingerprint. Keep the existing offline passage cache usable for regular reading. If the interlinear endpoint is unavailable, retain the original lines and show the interlinear availability status. Render returned words, lemmas, and English strings as text nodes.

## Build and load an alignment release

The gloss interlinear runs using `bcv.db` alone. For an alignment pilot, supply a local checkout of the pinned Clear.Bible release to the candidate tool. It reads a single chapter and writes candidates and unresolved cases. `--review-text` places the source, BSB, and NAS95 wording in the local review file. Keep that file with authorized local data.

```sh
python3 scripts/project-nas95-candidates.py data/bcv.db /path/to/Alignments 1 1 /tmp/genesis-1.candidates.jsonl --review-text
python3 scripts/project-nas95-candidates.py data/bcv.db /path/to/Alignments 43 1 /tmp/john-1.candidates.jsonl --review-text
```

Build the reviewed JSONL file from the decisions. Keep just the fields in `AlignmentGroup`, supply `provenance.reviewId`, and omit the candidate header and unresolved entries. Preserve the release’s input hashes, reviewer decisions, and Clear.Bible attribution in build records. Use the fingerprint command to create the initial manifest, then add a unique `releaseId` and the SHA-256 of the completed reviewed JSONL as `fileSha256`.

```sh
node scripts/build-nas95-alignments.js fingerprints data/bcv.db > /path/to/nas95-alignments.manifest.json
shasum -a 256 /path/to/nas95-alignments.v1.jsonl
node scripts/build-nas95-alignments.js import data/bcv.db /path/to/nas95-alignments.manifest.json /path/to/nas95-alignments.v1.jsonl /path/to/nas95-alignments.db
NAS95_ALIGNMENT_PATH=/path/to/nas95-alignments.db node server.js
```

The importer creates a new index and validates the reviewed inputs, token identities, and UTF-16 spans. The server checks the manifest against `bcv.db` on startup and exposes the **NAS95** option when it opens a compatible index. Coverage depends on the reviewed chapters in that index.

## Acceptance and rollout

- **Gloss pilot.** Confirm up to four lines per original word in Genesis 1:1 and John 1:1. Check a WLC Qal perfect, an LXX aorist, and a GNT imperfect. Verify Hebrew right-to-left order, Greek left-to-right order, original visibility, per-word details, missing annotation states, and narrow-screen wrapping. Check LXX numbering with Psalm 51:1. Document the glyphs and surface patterns that fail to map to tags.
- **NAS95 pilot.** Generate candidates for Genesis 1 and John 1 first. Include cases with repeated words, English phrase splits and reordered wording, Hebrew prefixes, an original-versification exception, and an omitted or variant verse in the review fixtures. Check displayed NAS95 spans against the exact current database strings. Reject changed text or a changed tokenizer version on import.
- **Release checks.** Validate that all reviewed source IDs resolve, target spans are ordered and within the correct verse, and every candidate has provenance. Check that multiword groups and explicit no-equivalent decisions render correctly. Report candidate, reviewed, unresolved, and non-equivalent counts by book. Rebuild twice from the same inputs and compare output hashes. Scale the reviewed release a book at a time with coverage visible in the app.
