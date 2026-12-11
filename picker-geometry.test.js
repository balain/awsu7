const assert = require('node:assert/strict');
const test = require('node:test');
const { buildAdaptiveWheelLayout, clampWheelAnchor, computePagedBlockItems } = require('./picker-geometry.js');

const phone = [390, 844];

test('keeps the wheel anchor inside the viewport', () => {
  const { cx, cy } = clampWheelAnchor(-50, 9999, ...phone);
  assert.ok(cx > 0 && cx < phone[0] && cy > 0 && cy < phone[1]);
});

test('places every chapter on a ring inside the viewport', () => {
  for (const count of [1, 21, 50, 150]) {
    const layout = buildAdaptiveWheelLayout(count, 200, 300, 1, ...phone);
    assert.equal(layout.isPaged, false, String(count));
    assert.equal(layout.rings.reduce((total, ring) => total + ring.angles.length, 0), count);
    const half = layout.pillSize / 2;
    for (const { radius, angles } of layout.rings) {
      for (const angle of angles) {
        const x = layout.cx + radius * Math.cos(angle);
        const y = layout.cy + radius * Math.sin(angle);
        assert.ok(x - half >= 0 && x + half <= phone[0] && y - half >= 0 && y + half <= phone[1], count + ' at ' + angle);
      }
    }
  }
});

test('pages large wheels into blocks that cover every item once', () => {
  const layout = buildAdaptiveWheelLayout(150, 200, 300, 1.5, ...phone);
  assert.equal(layout.isPaged, true);
  const values = layout.blocks.flatMap((_, index) => computePagedBlockItems(layout, index).specs.map(({ value }) => value));
  assert.deepEqual(values, Array.from({ length: 150 }, (_, index) => index + 1));
});
