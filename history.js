// Pure helpers for History entries.
import { books } from './reference-parser.js';

// History holds reference lookups (keyed by their label, no mode) and Text/Cross searches.
const normalizeQuery = (query) => query.replace(/[“”]/g, '"').replace(/\s+/g, ' ').trim();
const historyQuery = (entry) => entry.mode ? entry.query : entry.label;
const historyBookName = (entry) => entry.book ? books[entry.book - 1]?.[1] ?? '' : '';

function historyText(entry) {
  if (!entry.mode) return entry.label;
  const book = historyBookName(entry);
  return (entry.mode === 'cross' ? 'Cross: ' : 'Text: ') + entry.query + (book ? ' · ' + book : '');
}

export { normalizeQuery, historyQuery, historyBookName, historyText };
