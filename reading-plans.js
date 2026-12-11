// Reading plans and the arithmetic of following one. Pure, so `node --test` can check it.
// Each plan spreads its chapters evenly over its days, in canonical order, so the data is a
// list of lookups ("Genesis 1-3; Exodus 1") that works offline with the app.
import { books } from './reference-parser.js';

function spreadChapters(firstBook, lastBook, dayCount) {
  const chapters = [];
  for (let book = firstBook; book <= lastBook; book++) {
    for (let chapter = 1; chapter <= books[book - 1][2]; chapter++) chapters.push([book, chapter]);
  }
  return Array.from({ length: dayCount }, (_, day) => {
    const today = chapters.slice(Math.floor(day * chapters.length / dayCount),
      Math.floor((day + 1) * chapters.length / dayCount));
    const runs = [];
    for (const [book, chapter] of today) {
      const run = runs.at(-1);
      if (run?.book === book) run.last = chapter;
      else runs.push({ book, first: chapter, last: chapter });
    }
    return runs.map(({ book, first, last }) =>
      books[book - 1][1] + ' ' + first + (last > first ? '-' + last : '')).join('; ');
  });
}

const readingPlans = [
  { id: 'bible-year', name: 'The Bible in a year', days: spreadChapters(1, 66, 365) },
  { id: 'nt-90', name: 'The New Testament in 90 days', days: spreadChapters(40, 66, 90) },
];

// Whole days from `start` to `today`, both YYYY-MM-DD, so time zones and DST don't matter.
function daysSince(start, today) {
  return Math.round((Date.parse(today) - Date.parse(start)) / 86400000);
}

// The reading to show: the earliest day not yet done, so missed days come back to be caught up.
// `due` keeps counting past the plan's end, so an unfinished last day still shows as behind.
function planStatus(plan, { start, done = [] }, today) {
  const finished = new Set(done);
  const due = daysSince(start, today);
  const next = plan.days.findIndex((_, day) => !finished.has(day));
  let behind = 0;
  for (let day = 0; day < Math.min(due, plan.days.length); day++) if (!finished.has(day)) behind++;
  return { next, due, behind, doneCount: finished.size };
}

export { readingPlans, daysSince, planStatus };
