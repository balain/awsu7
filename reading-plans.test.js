const assert = require('node:assert/strict');
const test = require('node:test');
const { parseReference, splitReferences } = require('./reference-parser.js');
const { readingPlans, planStatus } = require('./reading-plans.js');

test('every reading plan reference parses', () => {
  assert.ok(readingPlans.length >= 2);
  for (const plan of readingPlans) {
    for (const [day, reading] of plan.days.entries()) {
      assert.ok(reading, plan.id + ' day ' + (day + 1) + ' is empty');
      for (const reference of splitReferences(reading)) assert.doesNotThrow(() => parseReference(reference), reading);
    }
  }
});

test('the plans cover their chapters once each, in order', () => {
  const chapterCount = (plan) => plan.days.join('; ').split('; ').reduce((sum, reference) => {
    const { spans } = parseReference(reference);
    return sum + spans[0].endChapter - spans[0].startChapter + 1;
  }, 0);
  const [year, newTestament] = readingPlans;
  assert.equal(year.days.length, 365);
  assert.equal(chapterCount(year), 1189);
  assert.equal(year.days[0], 'Genesis 1-3');
  assert.equal(year.days.at(-1), 'Revelation 19-22');
  assert.equal(newTestament.days.length, 90);
  assert.equal(chapterCount(newTestament), 260);
});

test('missed days come back before today, and behind counts only past days', () => {
  const plan = { days: ['a', 'b', 'c', 'd', 'e'] };
  assert.deepEqual(planStatus(plan, { start: '2026-03-01' }, '2026-02-27'), { next: 0, due: -2, behind: 0, doneCount: 0 });
  assert.deepEqual(planStatus(plan, { start: '2026-03-01', done: [0, 2] }, '2026-03-03'), { next: 1, due: 2, behind: 1, doneCount: 2 });
  // Across the March DST change, and past the end of the plan.
  assert.deepEqual(planStatus(plan, { start: '2026-03-07', done: [0, 1, 2] }, '2026-03-09'), { next: 3, due: 2, behind: 0, doneCount: 3 });
  assert.deepEqual(planStatus(plan, { start: '2026-01-01', done: [0, 1, 2, 3] }, '2026-12-09'), { next: 4, due: 342, behind: 1, doneCount: 4 });
  assert.deepEqual(planStatus(plan, { start: '2026-01-01', done: [0, 1, 2, 3, 4] }, '2026-12-09'), { next: -1, due: 342, behind: 0, doneCount: 5 });
});
