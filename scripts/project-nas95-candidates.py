"""Project Clear.Bible BSB groups for one chapter into a local NAS95 review queue."""
import argparse
import csv
from collections import defaultdict
from difflib import SequenceMatcher
from hashlib import sha256
import json
from pathlib import Path
import re
import sqlite3
import unicodedata

SOURCE_ID = re.compile(r"[no](\d{2})(\d{3})(\d{3})(\d{3})(?:\d)?$")
TARGET_ID = re.compile(r"(\d{2})(\d{3})(\d{3})(\d{3})$")
APOSTROPHES = "'’"
FUNCTION_WORDS = {"a", "an", "and", "but", "for", "in", "of", "on", "or", "that", "the", "to", "with"}


def coordinate(pattern, value):
    match = pattern.fullmatch(value)
    return tuple(map(int, match.groups())) if match else None


def english_key(text):
    return unicodedata.normalize("NFKC", text).casefold().replace("’", "'")


def original_key(text):
    decomposed = unicodedata.normalize("NFD", text).casefold()
    return "".join(ch for ch in decomposed if unicodedata.category(ch)[0] == "L")


def nas95_words(text):
    categories = [unicodedata.category(c)[0] for c in text]
    offsets = [0]
    for character in text:
        offsets.append(offsets[-1] + (2 if ord(character) > 0xFFFF else 1))
    words = []
    i = 0
    while i < len(text):
        if categories[i] not in "LN":
            i += 1
            continue
        start = i
        i += 1
        while i < len(text):
            internal_apostrophe = text[i] in APOSTROPHES and i + 1 < len(text) and categories[i + 1] in "LN"
            if categories[i] not in "LMN" and not internal_apostrophe:
                break
            i += 1
        words.append((english_key(text[start:i]), offsets[start], offsets[i]))
    return words


def candidate_positions(left, right):
    if left == right:
        return {i: i for i in range(len(left))}

    def occurrences(haystack, needle):
        length = len(needle)
        return [i for i in range(len(haystack) - length + 1) if haystack[i:i + length] == needle]

    mapping = {}
    for a, b, length in SequenceMatcher(None, left, right, autojunk=False).get_matching_blocks():
        if not length:
            continue
        segment = left[a:a + length]
        if len(occurrences(left, segment)) == len(occurrences(right, segment)) == 1 and (
                length > 1 or len(segment[0]) >= 4 and segment[0] not in FUNCTION_WORDS):
            mapping.update((a + i, b + i) for i in range(length))
    used = set(mapping.values())
    for length in range(min(8, len(left), len(right)), 1, -1):
        for start in range(len(left) - length + 1):
            original = range(start, start + length)
            if any(index in mapping for index in original):
                continue
            segment = left[start:start + length]
            targets = occurrences(right, segment)
            if len(targets) == 1 and len(occurrences(left, segment)) == 1:
                target = range(targets[0], targets[0] + length)
                if used.isdisjoint(target):
                    mapping.update(zip(original, target))
                    used.update(target)
    return mapping


def read_tsv(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        yield from csv.DictReader(stream, delimiter="\t")


def source_crosswalk(db, corpus, book, source_path):
    grouped = defaultdict(list)
    source_texts = {}
    for row in read_tsv(source_path):
        position = coordinate(SOURCE_ID, row["id"])
        if position and position[0] == book:
            grouped[position].append(row)
            source_texts[row["id"]] = dict(form=row["text"], lemma=row.get("lemma"), strong=row.get("strongs"))

    mapped = defaultdict(list)
    verse_map = db.execute("""
        SELECT src_chapter, src_verse, book_id, chapter, verse
        FROM versification_map WHERE tradition = 'Heb' AND src_book_id = ?
    """, (book,))
    hebrew = {(ch, v): (b, cn, vn) for ch, v, b, cn, vn in verse_map}
    for token in db.execute("""
        SELECT book_id, chapter, verse, word_num, src_chapter, src_verse, src_part, surface, lemma
        FROM tokens WHERE corpus = ? AND book_id = ? ORDER BY chapter, verse, word_num
    """, (corpus, book)):
        b, ch, v, word, source_ch, source_v, _, _, _ = token
        position = (b, source_ch if source_ch is not None else ch, source_v if source_v is not None else v, word)
        mapped[position].append(token)
    crosswalk = {}
    for position, rows in grouped.items():
        b, ch, v, word = position
        candidates = mapped[position] if corpus == "GNT" else mapped[(*hebrew.get((ch, v), (b, ch, v)), word)]
        if len(candidates) != 1:
            continue
        b, canonical_ch, canonical_v, word, source_ch, source_v, part, surface, lemma = candidates[0]
        if original_key("".join(row["text"] for row in rows)) != original_key(surface or ""):
            continue
        if corpus == "GNT" and any(original_key(row["lemma"]) != original_key(lemma or "") for row in rows):
            continue
        ids = [row["id"] for row in rows]
        for identifier in ids:
            if corpus == "WLC":
                source_texts[identifier]["installedWordLemma"] = lemma
            crosswalk[identifier] = dict(corpus=corpus, canonicalRef=[b, canonical_ch, canonical_v],
                                        nativeRef=[b, source_ch, source_v] if source_ch is not None else None,
                                        nativePart=part, wordNum=word, upstreamIds=ids)
    return crosswalk, source_texts


def project(db, root, book, chapter):
    corpus, source, testament = ("WLC", "WLCM", "ot") if book < 40 else ("GNT", "SBLGNT", "nt")
    data = root / "data"
    inputs = {
        "source": data / "sources" / (source + ".tsv"),
        "target": data / "eng" / "targets" / "BSB" / (testament + "_BSB.tsv"),
        "groups": data / "eng" / "alignments" / "BSB" / (source + "-BSB-manual.json"),
    }
    originals, source_texts = source_crosswalk(db, corpus, book, inputs["source"])
    bsb = defaultdict(dict)
    bsb_texts = {}
    for row in read_tsv(inputs["target"]):
        position = coordinate(TARGET_ID, row["id"])
        if position and position[:2] == (book, chapter) and not row["exclude"]:
            bsb[position[2]][row["id"]] = english_key(row["text"])
            bsb_texts[row["id"]] = row["text"]
    target_verses = dict(db.execute("""
        SELECT verse, text FROM verses WHERE translation = 'NASB' AND book_id = ? AND chapter = ? ORDER BY verse
    """, (book, chapter)))
    if not target_verses:
        raise ValueError("No NAS95 chapter was found.")
    nas95 = {v: nas95_words(text) for v, text in target_verses.items()}
    maps = {}
    for verse, entries in bsb.items():
        left = list(entries.values())
        right = [key for key, _, _ in nas95.get(verse, [])]
        mapping = candidate_positions(left, right)
        maps[verse] = {identifier: mapping.get(i) for i, identifier in enumerate(entries)}
    with inputs["groups"].open(encoding="utf-8") as stream:
        records = json.load(stream)["records"]
    checksums = {name: sha256(path.read_bytes()).hexdigest() for name, path in inputs.items()}
    target_digest = sha256(json.dumps(target_verses, ensure_ascii=False).encode()).hexdigest()
    return checksums, target_digest, records, originals, nas95, maps, source_texts, bsb_texts, target_verses


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", type=Path)
    parser.add_argument("clear_bible", type=Path, help="A checkout at a pinned Clear.Bible revision")
    parser.add_argument("book", type=int)
    parser.add_argument("chapter", type=int)
    parser.add_argument("output", type=Path)
    parser.add_argument("--review-text", action="store_true", help="Include source and English wording for local review")
    args = parser.parse_args()
    if not 1 <= args.book <= 66 or not 1 <= args.chapter <= 150:
        parser.error("Enter canonical book and chapter numbers.")
    database = sqlite3.connect(args.database.resolve().as_uri() + "?mode=ro", uri=True)
    try:
        hashes, target_digest, records, originals, nas95, maps, source_texts, bsb_texts, target_verses = project(
            database, args.clear_bible, args.book, args.chapter)
    finally:
        database.close()
    counts = defaultdict(int)
    with args.output.open("x", encoding="utf-8") as stream:
        header = dict(version=1, bookId=args.book, chapter=args.chapter, upstreamHashes=hashes, chapterHash=target_digest)
        stream.write(json.dumps({"manifest": header}, ensure_ascii=False) + "\n")
        for record in records:
            target_ids = record["target"]
            positions = [coordinate(TARGET_ID, identifier) for identifier in target_ids]
            if not any(pos and pos[:2] == (args.book, args.chapter) for pos in positions):
                continue
            ids = record["source"]
            members = {}
            for identifier in ids:
                match = originals.get(identifier)
                if match:
                    key = (*match["canonicalRef"], match["wordNum"])
                    member = members.setdefault(key, dict(match, upstreamIds=[]))
                    if identifier not in member["upstreamIds"]:
                        member["upstreamIds"].append(identifier)
            source_members = [members[key] for key in sorted(members)]
            issues, targets = [], []
            if any(i not in originals for i in ids):
                issues.append("unresolved_original")
            requested = {(args.book, args.chapter)}
            target_refs = {pos[:3] for pos in positions if pos}
            if any(pos is None or pos[:2] not in requested for pos in positions) or len(target_refs) != 1 or (
                    source_members and {tuple(s["canonicalRef"]) for s in source_members} != target_refs):
                issues.append("verse_boundary_requires_review")
            for identifier, position in zip(target_ids, positions):
                if not position or position[:2] not in requested:
                    continue
                verse = position[2]
                index = maps.get(verse, {}).get(identifier)
                if index is None:
                    issues.append("unresolved_target")
                    continue
                _, start, end = nas95[verse][index]
                targets.append(dict(edition="NAS95", canonicalRef=list(position[:3]), wordNum=index + 1,
                                    start=start, end=end))
            targets.sort(key=lambda member: (*member["canonicalRef"], member["wordNum"]))
            if len({(*member["canonicalRef"], member["wordNum"]) for member in targets}) != len(targets):
                issues.append("duplicate_target")
            ready = not issues and bool(source_members) and bool(targets)
            status = "candidate" if ready else "needs_direct_review"
            counts[status] += 1
            upstream = record.get("meta", {}).get("id") or sha256(
                json.dumps([ids, target_ids]).encode()).hexdigest()[:24]
            row = dict(id="clear-bsb:" + upstream, relation="translation", source=source_members, target=targets,
                       status=status, issues=sorted(set(issues)), upstreamSourceIds=ids, upstreamTargetIds=target_ids,
                       provenance=dict(method="bsb_projection", clearBibleGroupIds=[upstream]))
            if args.review_text:
                row["reviewText"] = dict(
                    original=[source_texts.get(identifier) for identifier in ids],
                    bsb=[bsb_texts.get(identifier) for identifier in target_ids],
                    nas95={str(v): target_verses.get(v) for b, ch, v in sorted(target_refs)
                           if (b, ch) == (args.book, args.chapter)},
                )
            stream.write(json.dumps(row, ensure_ascii=False) + "\n")
    print(json.dumps(dict(counts), sort_keys=True))


if __name__ == "__main__":
    main()
