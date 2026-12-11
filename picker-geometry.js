// Layout math for the passage picker's chapter and verse wheels. Pure, apart from defaulting to
// the window size.

const WHEEL_PAD = 6;
const WHEEL_HUB_RADIUS = 21;
const WHEEL_DEADZONE = 22;
const WHEEL_CONTROLS_HEIGHT = 42;
const SVG_NS = 'http://www.w3.org/2000/svg';

function clampWheelAnchor(anchorX, anchorY, vw, vh) {
  const minX = Math.min(vw / 2, WHEEL_PAD + WHEEL_HUB_RADIUS);
  const maxX = Math.max(vw / 2, vw - WHEEL_PAD - WHEEL_HUB_RADIUS);
  const minY = Math.min(vh / 2, WHEEL_PAD + WHEEL_HUB_RADIUS);
  const maxY = Math.max(vh / 2, vh - WHEEL_PAD - WHEEL_HUB_RADIUS);
  return {
    cx: Math.min(Math.max(anchorX, minX), maxX),
    cy: Math.min(Math.max(anchorY, minY), maxY),
  };
}

function findValidArc(cx, cy, r, padX, padY, bounds) {
  const xMin = bounds.left + padX;
  const xMax = bounds.right - padX;
  const yMin = bounds.top + padY;
  const yMax = bounds.bottom - padY;
  if (xMin > xMax || yMin > yMax) return null;
  if (cx - r >= xMin && cx + r <= xMax && cy - r >= yMin && cy + r <= yMax) {
    return { fullCircle: true, start: -Math.PI / 2, span: 2 * Math.PI };
  }
  const samples = 360;
  const ok = new Uint8Array(samples);
  let validCount = 0;
  for (let k = 0; k < samples; k++) {
    const a = -Math.PI / 2 + (2 * Math.PI * k) / samples;
    const x = cx + r * Math.cos(a);
    const y = cy + r * Math.sin(a);
    if (x >= xMin && x <= xMax && y >= yMin && y <= yMax) {
      ok[k] = 1;
      validCount++;
    }
  }
  if (validCount === 0) return null;
  if (validCount === samples) {
    return { fullCircle: true, start: -Math.PI / 2, span: 2 * Math.PI };
  }
  let bestStart = 0;
  let bestLen = 0;
  for (let k = 0; k < samples; k++) {
    if (ok[k] && !ok[(k - 1 + samples) % samples]) {
      let len = 0;
      while (len < samples && ok[(k + len) % samples]) len++;
      if (len > bestLen) {
        bestLen = len;
        bestStart = k;
      }
    }
  }
  return {
    fullCircle: false,
    start: -Math.PI / 2 + (2 * Math.PI * bestStart) / samples,
    span: (2 * Math.PI * (bestLen - 1)) / samples,
  };
}

function normalizeAngleToArc(angle, arcStart) {
  let a = angle;
  while (a < arcStart) a += 2 * Math.PI;
  while (a >= arcStart + 2 * Math.PI) a -= 2 * Math.PI;
  return a;
}

function buildAdaptiveWheelLayout(itemCount, anchorX, anchorY, scale, vw = window.innerWidth, vh = window.innerHeight) {
  return buildWheelLayout(itemCount, anchorX, anchorY, vw, vh, scale) ??
    buildWheelLayout(itemCount, vw / 2, vh / 2, vw, vh, scale);
}

function buildWheelLayout(itemCount, anchorX, anchorY, vw, vh, scale) {
  const { cx, cy } = clampWheelAnchor(anchorX, anchorY, vw, vh);
  const bounds = { left: WHEEL_PAD, right: vw - WHEEL_PAD, top: WHEEL_PAD, bottom: vh - WHEEL_PAD };

  let pillSize;
  let firstRadius;
  let ringStep;
  let minChord;
  if (itemCount <= 10) {
    pillSize = 28;
    firstRadius = 38;
    ringStep = 31;
    minChord = 31;
  } else if (itemCount <= 28) {
    pillSize = 25;
    firstRadius = 38;
    ringStep = 28;
    minChord = 27.5;
  } else if (itemCount <= 55) {
    pillSize = 23;
    firstRadius = 37;
    ringStep = 26;
    minChord = 25.2;
  } else {
    pillSize = 22;
    firstRadius = 36;
    ringStep = 24.5;
    minChord = 23.8;
  }

  const sizeDelta = pillSize * (scale - 1);
  pillSize += sizeDelta;
  firstRadius += sizeDelta / 2;
  ringStep += sizeDelta;
  minChord += sizeDelta;

  const pillR = pillSize / 2;
  const maxDirectR = Math.min(160 * scale, Math.max(vw, vh) * 0.45);
  let remaining = itemCount;
  const rings = [];

  for (let r = firstRadius; r <= maxDirectR && remaining > 0; r += ringStep) {
    const arc = findValidArc(cx, cy, r, pillR, pillR, bounds);
    if (!arc || arc.span < 0.25) break;
    const deltaA = 2 * Math.asin(Math.min(1, minChord / (2 * r)));
    const availableSpan = Math.min(arc.span, 2 * Math.PI - deltaA);
    const cap = arc.fullCircle
      ? Math.floor((2 * Math.PI) / deltaA)
      : Math.floor(availableSpan / deltaA) + 1;
    if (cap <= 0) continue;
    const count = Math.min(remaining, cap);
    const angles = [];
    if (arc.fullCircle) {
      for (let i = 0; i < count; i++) {
        angles.push(-Math.PI / 2 + (2 * Math.PI * i) / count);
      }
    } else if (count === 1) {
      angles.push(arc.start + arc.span / 2);
    } else {
      const mid = arc.start + arc.span / 2;
      const usedSpan = count === cap ? availableSpan :
        Math.min(availableSpan, (count - 1) * Math.max(deltaA, (minChord + 6) / r));
      const localStart = mid - usedSpan / 2;
      for (let i = 0; i < count; i++) {
        angles.push(localStart + (usedSpan * i) / (count - 1));
      }
    }
    rings.push({
      radius: r,
      fullCircle: arc.fullCircle,
      firstAngle: angles[0],
      lastAngle: angles[angles.length - 1],
      angles,
    });
    remaining -= count;
  }

  if (remaining === 0) {
    const maxItemRadius = rings.length ? rings[rings.length - 1].radius : firstRadius;
    return {
      isPaged: false,
      vw,
      vh,
      cx,
      cy,
      bounds,
      pillSize,
      rings,
      maxItemRadius,
      maxHitRadius: maxItemRadius + pillR + 16,
    };
  }

  const blockSize = itemCount <= 100 ? 20 : (itemCount <= 156 ? 25 : 26);
  const blocks = [];
  for (let start = 1; start <= itemCount; start += blockSize) {
    blocks.push({ start, end: Math.min(start + blockSize - 1, itemCount) });
  }
  const blockWidth = 40 * scale;
  const blockHeight = 21 * scale;
  const pagedPillSize = 22 * scale;
  const blockOffset = (blockWidth - 40) / 2;
  const outerGap = 36 + blockOffset + (pagedPillSize - 22) / 2;
  const outerStep = pagedPillSize + 3;

  for (let innerRadius = 48 + blockOffset; innerRadius <= 96 + blockOffset; innerRadius += 4) {
    const arc = findValidArc(cx, cy, innerRadius, blockWidth / 2, blockHeight / 2, bounds);
    if (!arc || arc.span < 1.2) continue;
    const blockAngles = [];
    for (let i = 0; i < blocks.length; i++) {
      blockAngles.push(
        arc.fullCircle
          ? -Math.PI / 2 + (2 * Math.PI * i) / blocks.length
          : arc.start + (arc.span * i) / Math.max(1, blocks.length - 1),
      );
    }
    let overlap = false;
    for (let i = 0; i < blockAngles.length && !overlap; i++) {
      for (let j = i + 1; j < blockAngles.length; j++) {
        const dx = Math.abs(Math.cos(blockAngles[i]) - Math.cos(blockAngles[j])) * innerRadius;
        const dy = Math.abs(Math.sin(blockAngles[i]) - Math.sin(blockAngles[j])) * innerRadius;
        if (dx < blockWidth + 2 && dy < blockHeight + 2) {
          overlap = true;
          break;
        }
      }
    }
    if (overlap) continue;

    const maxOuterRadius = innerRadius + outerGap + outerStep * 2;
    const layout = {
      isPaged: true,
      vw,
      vh,
      cx,
      cy,
      bounds,
      blocks,
      blockAngles,
      blockFullCircle: arc.fullCircle,
      innerRadius,
      outerGap,
      outerStep,
      splitRadius: innerRadius + 16 * scale,
      pillSize: pagedPillSize,
      blockWidth,
      blockHeight,
      maxItemRadius: maxOuterRadius,
      maxHitRadius: maxOuterRadius + pagedPillSize / 2 + 16,
    };
    // The first block is the longest and all blocks have the same available fan width.
    if (computePagedBlockItems(layout, 0).specs.length === blocks[0].end) {
      return layout;
    }
  }
  return null;
}

function computePagedBlockItems(wheel, blockIndex) {
  const { start, end } = wheel.blocks[blockIndex];
  const blockAngle = wheel.blockAngles[blockIndex];
  const count = end - start + 1;
  const pillR = wheel.pillSize / 2;
  const minChord = wheel.pillSize + 2;
  let rem = count;
  let value = start;
  const specs = [];
  const fanRings = [];

  for (let ringIdx = 0; ringIdx < 3 && rem > 0; ringIdx++) {
    const rOut = wheel.innerRadius + wheel.outerGap + ringIdx * wheel.outerStep;
    const valid = findValidArc(wheel.cx, wheel.cy, rOut, pillR, pillR, wheel.bounds);
    if (!valid || valid.span < 0.25) break;
    const fanHalf = Math.min(Math.PI * 0.48, valid.span / 2);
    let fanStart;
    let fanSpan;
    if (valid.fullCircle) {
      fanStart = blockAngle - fanHalf;
      fanSpan = fanHalf * 2;
    } else {
      const normalized = normalizeAngleToArc(blockAngle, valid.start);
      const clampedCenter = Math.min(Math.max(normalized, valid.start + fanHalf), valid.start + valid.span - fanHalf);
      fanSpan = Math.min(valid.span, fanHalf * 2);
      fanStart = Math.max(valid.start, Math.min(valid.start + valid.span - fanSpan, clampedCenter - fanSpan / 2));
    }
    const deltaA = 2 * Math.asin(Math.min(1, minChord / (2 * rOut)));
    const cap = Math.floor(fanSpan / deltaA) + 1;
    if (cap <= 0) continue;
    const take = Math.min(rem, cap);
    const mid = fanStart + fanSpan / 2;
    const usedSpan = take < cap ? Math.min(fanSpan, (take - 1) * Math.max(deltaA, (wheel.pillSize + 6) / rOut)) : fanSpan;
    const s0 = mid - usedSpan / 2;
    const ringAngles = [];
    for (let i = 0; i < take; i++) {
      const a = take === 1 ? mid : s0 + (usedSpan * i) / (take - 1);
      const x = wheel.cx + rOut * Math.cos(a);
      const y = wheel.cy + rOut * Math.sin(a);
      specs.push({ value: value++, x, y, angle: a });
      ringAngles.push(a);
    }
    fanRings.push({
      radius: rOut,
      fullCircle: false,
      firstAngle: ringAngles[0],
      lastAngle: ringAngles[ringAngles.length - 1],
    });
    rem -= take;
  }
  return { specs, fanRings };
}

function buildSectorPathData(cx, cy, outerR, startAngle, endAngle) {
  const span = endAngle - startAngle;
  if (span <= 0.01) return '';
  const x1 = cx + outerR * Math.cos(startAngle);
  const y1 = cy + outerR * Math.sin(startAngle);
  const x2 = cx + outerR * Math.cos(endAngle);
  const y2 = cy + outerR * Math.sin(endAngle);
  const largeArc = span > Math.PI ? 1 : 0;
  return `M ${cx.toFixed(1)} ${cy.toFixed(1)} L ${x1.toFixed(1)} ${y1.toFixed(1)} A ${outerR.toFixed(1)} ${outerR.toFixed(1)} 0 ${largeArc} 1 ${x2.toFixed(1)} ${y2.toFixed(1)} Z`;
}

export {
  WHEEL_PAD, WHEEL_HUB_RADIUS, WHEEL_DEADZONE, WHEEL_CONTROLS_HEIGHT, SVG_NS, clampWheelAnchor,
  normalizeAngleToArc, buildAdaptiveWheelLayout, computePagedBlockItems, buildSectorPathData,
};
