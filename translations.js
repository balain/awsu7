// English translation choices: inline `@` tags, saved selection, and word differences.

const tagsAtEnd = /(?:[\s,]*@[\p{L}\p{N}]*)+[\s,]*$/u;
const wordPattern = /[\p{L}\p{N}][\p{L}\p{N}\p{M}'’]*/gu;

// Splits trailing tags from a reference: `John 3:16 @KJV, @leb` → `John 3:16` and ['KJV', 'LEB'].
export function extractTranslationTags(value) {
  const match = value.match(tagsAtEnd);
  if (!match) return { reference: value.trim(), tags: [] };
  const tags = [...match[0].matchAll(/@([\p{L}\p{N}]*)/gu)].map(([, id]) => id.toUpperCase());
  return { reference: value.slice(0, match.index).trim(), tags };
}

// Returns the tagged translations in order without repeats, or an error naming an unknown tag.
export function resolveTranslationTags(tags, available) {
  const translations = [];
  for (const tag of tags) {
    if (!available.includes(tag)) {
      return { error: (tag ? 'Unknown translation @' + tag : 'Add a translation after @') +
        '. Use ' + available.map((id) => '@' + id).join(', ') + '.' };
    }
    if (!translations.includes(tag)) translations.push(tag);
  }
  return { translations };
}

export function formatTranslationTags(translations) {
  return translations?.length ? ' ' + translations.map((id) => '@' + id).join(' ') : '';
}

// Keeps saved choices that are still available. New translations join the end of the order unchecked.
export function normalizeTranslationChoice(saved, available) {
  const order = (Array.isArray(saved?.order) ? saved.order : []).filter((id, index, list) =>
    available.includes(id) && list.indexOf(id) === index);
  order.push(...available.filter((id) => !order.includes(id)));
  const chosen = new Set(Array.isArray(saved?.selected) ? saved.selected : []);
  let selected = order.filter((id) => chosen.has(id));
  if (!selected.length) selected = [available.includes('NASB') ? 'NASB' : order[0]];
  return { order, selected };
}

function words(text) {
  return [...text.matchAll(wordPattern)].map((match) => ({
    key: match[0].toLowerCase().replace(/’/g, "'"),
    start: match.index,
    end: match.index + match[0].length,
  }));
}

// UTF-16 [start, end) ranges of the words in `other` that are not part of the longest common
// word sequence with `primary`. Case and punctuation are ignored. Neighboring words share one range.
export function differingRanges(primary, other) {
  const left = words(primary);
  const right = words(other);
  const lengths = Array.from({ length: left.length + 1 }, () => new Uint16Array(right.length + 1));
  for (let i = left.length - 1; i >= 0; i--) {
    for (let j = right.length - 1; j >= 0; j--) {
      lengths[i][j] = left[i].key === right[j].key
        ? lengths[i + 1][j + 1] + 1 : Math.max(lengths[i + 1][j], lengths[i][j + 1]);
    }
  }
  const differing = [];
  let i = 0;
  let j = 0;
  while (j < right.length) {
    if (i < left.length && left[i].key === right[j].key) {
      i++;
      j++;
    } else if (i < left.length && lengths[i + 1][j] >= lengths[i][j + 1]) {
      i++;
    } else {
      differing.push(j++);
    }
  }
  const ranges = [];
  for (const index of differing) {
    const last = ranges.at(-1);
    if (last && last.index === index - 1) {
      last.range[1] = right[index].end;
      last.index = index;
    } else {
      ranges.push({ index, range: [right[index].start, right[index].end] });
    }
  }
  return ranges.map(({ range }) => range);
}
