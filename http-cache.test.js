const assert = require('node:assert/strict');
const test = require('node:test');
const { brotliDecompressSync, gunzipSync } = require('node:zlib');
const { chooseEncoding, matchesTag, precompress, sendBody, weakTag } = require('./http-cache');

test('chooseEncoding prefers br, honors q values, and falls back to identity', () => {
  assert.equal(chooseEncoding('gzip, deflate, br'), 'br');
  assert.equal(chooseEncoding('gzip'), 'gzip');
  assert.equal(chooseEncoding('br;q=0, gzip'), 'gzip');
  assert.equal(chooseEncoding('br;q=0.5, gzip;q=0.8'), 'gzip');
  assert.equal(chooseEncoding('*'), 'br');
  assert.equal(chooseEncoding('*, br;q=0'), 'gzip');
  assert.equal(chooseEncoding('identity'), null);
  assert.equal(chooseEncoding(''), null);
  assert.equal(chooseEncoding(undefined), null);
});

test('matchesTag compares weak and strong forms and accepts lists and *', () => {
  const tag = weakTag('body');
  assert.ok(matchesTag(tag, tag));
  assert.ok(matchesTag('"x", ' + tag.replace(/^W\//, ''), tag));
  assert.ok(matchesTag('*', tag));
  assert.ok(!matchesTag(weakTag('other'), tag));
  assert.ok(!matchesTag(undefined, tag));
});

function capture(method, acceptEncoding) {
  const response = {};
  const req = { method, headers: acceptEncoding === undefined ? {} : { 'accept-encoding': acceptEncoding } };
  const res = {
    writeHead(status, headers) {
      Object.assign(response, { status, headers });
      return this;
    },
    end(body) {
      response.body = body;
    },
  };
  return { req, res, response };
}

test('sendBody compresses large bodies and leaves small ones alone', () => {
  const body = Buffer.from(JSON.stringify(Array.from({ length: 500 }, (_, index) => ({ verse: index, text: 'In the beginning' }))));

  const br = capture('GET', 'gzip, br');
  sendBody(br.req, br.res, 200, { 'Content-Type': 'application/json' }, body);
  assert.equal(br.response.headers['Content-Encoding'], 'br');
  assert.equal(br.response.headers.Vary, 'Accept-Encoding');
  assert.equal(br.response.headers['Content-Length'], br.response.body.length);
  assert.ok(br.response.body.length < body.length / 4);
  assert.deepEqual(brotliDecompressSync(br.response.body), body);

  const gzip = capture('GET', 'gzip');
  sendBody(gzip.req, gzip.res, 200, {}, body);
  assert.equal(gzip.response.headers['Content-Encoding'], 'gzip');
  assert.deepEqual(gunzipSync(gzip.response.body), body);

  const identity = capture('GET');
  sendBody(identity.req, identity.res, 200, {}, body);
  assert.equal(identity.response.headers['Content-Encoding'], undefined);
  assert.equal(identity.response.body, body);

  const small = capture('GET', 'br');
  sendBody(small.req, small.res, 200, {}, Buffer.from('{}'));
  assert.equal(small.response.headers['Content-Encoding'], undefined);
  assert.equal(small.response.headers['Content-Length'], 2);

  const head = capture('HEAD', 'br');
  sendBody(head.req, head.res, 200, {}, body);
  assert.equal(head.response.headers['Content-Encoding'], 'br');
  assert.equal(head.response.body, undefined);
});

test('sendBody uses precompressed variants when they exist', () => {
  const body = Buffer.from('x'.repeat(5000));
  const variants = precompress(body);
  const { req, res, response } = capture('GET', 'br');
  sendBody(req, res, 200, {}, body, variants);
  assert.equal(response.body, variants.br);
  assert.deepEqual(precompress(Buffer.from('tiny')), { identity: Buffer.from('tiny') });
});
