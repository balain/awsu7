const assert = require('node:assert/strict');
const { mkdtempSync, rmSync } = require('node:fs');
const http = require('node:http');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const test = require('node:test');
const { createSessionNotes } = require('./session-notes-store');

const key = 'a'.repeat(48);

async function startNotes(context, options = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'session-notes-'));
  let time = 0;
  const warnings = [];
  const serve = createSessionNotes({
    path: join(dir, 'notes.sqlite'), key, verseCounts: [[31]],
    failureLimit: 3, failureWindowMs: 60_000, now: () => time, warn: (message) => warnings.push(message),
    ...options,
  });
  const server = http.createServer((req, res) => serve(req, res, req.url));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  context.after(() => {
    server.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const request = (authorization, headers = {}) => fetch(`http://127.0.0.1:${server.address().port}/api/session-notes`, {
    headers: { ...(authorization && { Authorization: 'Bearer ' + authorization }), ...headers },
  });
  const sync = (records, authorization = key) => fetch(`http://127.0.0.1:${server.address().port}/api/session-notes/annotations`, {
    method: records ? 'PUT' : 'GET',
    headers: { Authorization: 'Bearer ' + authorization, 'Content-Type': 'application/json' },
    body: records && JSON.stringify({ records }),
  });
  return { request, sync, warnings, advance: (ms) => { time += ms; } };
}

test('wrong keys are limited per client until the window passes', async (context) => {
  const { request, advance } = await startNotes(context);
  for (let attempt = 0; attempt < 3; attempt += 1) {
    assert.equal((await request('wrong')).status, 401);
  }
  const blocked = await request('wrong');
  assert.equal(blocked.status, 429);
  assert.equal(blocked.headers.get('retry-after'), '60');
  assert.match((await blocked.json()).error, /Try again in 1 minute\./);
  // While blocked, the right key gets the same answer, so a guess can't be confirmed.
  assert.equal((await request(key)).status, 429);

  advance(30_000);
  assert.equal((await request('wrong')).headers.get('retry-after'), '30');
  advance(30_000);
  assert.equal((await request(key)).status, 200);
  assert.equal((await request('wrong')).status, 401);
});

test('right keys and empty keys are never counted', async (context) => {
  const { request } = await startNotes(context);
  for (let attempt = 0; attempt < 10; attempt += 1) {
    assert.equal((await request(key)).status, 200);
    assert.equal((await request(' ')).status, 401);
    assert.equal((await request()).status, 401);
  }
  assert.equal((await request('wrong')).status, 401);
  assert.equal((await request('wrong')).status, 401);
  assert.equal((await request(key)).status, 200);
});

test('forwarded addresses separate clients only when the proxy is trusted', async (context) => {
  const forwarded = (address) => ({ 'X-Forwarded-For': `198.51.100.9, ${address}` });
  const trusted = await startNotes(context, { trustProxy: true });
  for (let attempt = 0; attempt < 3; attempt += 1) await trusted.request('wrong', forwarded('203.0.113.1'));
  assert.equal((await trusted.request('wrong', forwarded('203.0.113.1'))).status, 429);
  // A client can't escape the limit by adding its own entry in front of the proxy's.
  assert.equal((await trusted.request(key, { 'X-Forwarded-For': '192.0.2.7, 203.0.113.1' })).status, 429);
  assert.equal((await trusted.request(key, forwarded('203.0.113.2'))).status, 200);

  const untrusted = await startNotes(context);
  for (let attempt = 0; attempt < 3; attempt += 1) await untrusted.request('wrong', forwarded('203.0.113.1'));
  assert.equal((await untrusted.request(key, forwarded('203.0.113.2'))).status, 429);
});

test('short keys log a warning at startup', async (context) => {
  assert.equal((await startNotes(context)).warnings.length, 0);
  const { warnings, request } = await startNotes(context, { key: 'short' });
  assert.match(warnings[0], /SESSION_NOTES_KEY is 5 characters long\. Use at least 32/);
  assert.equal((await request('short')).status, 200);
});

test('annotations keep the newest version of each verse, including deletions', async (context) => {
  const { sync } = await startNotes(context);
  const john = { ref: '1:1:1', label: 'Genesis 1:1', highlight: 'yellow' };
  assert.deepEqual(await (await sync()).json(), { records: [] });

  let response = await sync([{ ...john, updated: 10 }, { ref: '1:1:2', label: 'Genesis 1:2', note: ' Spirit ', updated: 10 }]);
  assert.equal(response.status, 200);
  assert.deepEqual((await response.json()).records, [
    { ref: '1:1:1', updated: 10, label: 'Genesis 1:1', highlight: 'yellow' },
    { ref: '1:1:2', updated: 10, label: 'Genesis 1:2', note: 'Spirit' },
  ]);

  // An older change from another device loses; a newer one, or a newer deletion, wins.
  await sync([{ ...john, highlight: 'pink', updated: 5 }]);
  assert.equal((await (await sync()).json()).records[0].highlight, 'yellow');
  await sync([{ ...john, bookmarked: 99, updated: 20 }, { ref: '1:1:2', updated: 20, deleted: true }]);
  assert.deepEqual((await (await sync()).json()).records, [
    { ref: '1:1:1', updated: 20, label: 'Genesis 1:1', highlight: 'yellow', bookmarked: 99 },
    { ref: '1:1:2', updated: 20, deleted: true },
  ]);
  await sync([{ ...john, updated: 15 }]);
  assert.equal((await (await sync()).json()).records[0].updated, 20);
});

test('annotation sync rejects wrong keys and invalid records without changing anything', async (context) => {
  const { sync } = await startNotes(context);
  await sync([{ ref: '1:1:1', label: 'Genesis 1:1', highlight: 'yellow', updated: 1 }]);
  assert.equal((await sync([{ ref: '1:1:1', updated: 2, deleted: true }], 'wrong')).status, 401);
  for (const record of [
    { ref: '1:1:32', label: 'Genesis 1:32', highlight: 'yellow', updated: 2 },
    { ref: '2:1:1', label: 'Exodus 1:1', highlight: 'yellow', updated: 2 },
    { ref: '1:1:1', label: 'Genesis 1:1', highlight: 'red', updated: 2 },
    { ref: '1:1:1', label: 'Genesis 1:1', note: 'x'.repeat(501), updated: 2 },
    { ref: '1:1:1', label: 'Genesis 1:1', updated: 2 },
    { ref: '1:1:1', label: 'Genesis 1:1', highlight: 'green', updated: -1 },
  ]) {
    assert.equal((await sync([{ ref: '1:1:3', updated: 2, deleted: true }, record])).status, 400, JSON.stringify(record));
  }
  assert.deepEqual((await (await sync()).json()).records, [{ ref: '1:1:1', updated: 1, label: 'Genesis 1:1', highlight: 'yellow' }]);
});
