const { createHash } = require('node:crypto');
const { brotliCompressSync, gzipSync, constants } = require('node:zlib');

// Bodies smaller than this gain little from compression.
const minimumCompressedSize = 1024;

// Pick br or gzip from Accept-Encoding, honoring q=0. Returns null for identity.
function chooseEncoding(acceptEncoding = '') {
  const accepted = new Map();
  for (const part of acceptEncoding.toLowerCase().split(',')) {
    const [name, ...params] = part.trim().split(';');
    if (!name) continue;
    const quality = params.map((param) => param.trim().match(/^q=([\d.]+)$/)).find(Boolean);
    accepted.set(name, quality ? Number(quality[1]) : 1);
  }
  const quality = (name) => accepted.get(name) ?? (accepted.has('*') ? accepted.get('*') : 0);
  if (quality('br') > 0 && quality('br') >= quality('gzip')) return 'br';
  if (quality('gzip') > 0) return 'gzip';
  return null;
}

function compress(body, encoding, { level = 'fast' } = {}) {
  if (encoding === 'br') {
    return brotliCompressSync(body, {
      params: {
        [constants.BROTLI_PARAM_QUALITY]: level === 'best' ? 11 : 4,
        [constants.BROTLI_PARAM_SIZE_HINT]: body.length,
      },
    });
  }
  return gzipSync(body, { level: level === 'best' ? 9 : 6 });
}

// Compressed variants of a fixed body, built once.
function precompress(body) {
  const variants = { identity: body };
  if (body.length >= minimumCompressedSize) {
    variants.br = compress(body, 'br', { level: 'best' });
    variants.gzip = compress(body, 'gzip', { level: 'best' });
  }
  return variants;
}

const weakTag = (value) => 'W/"' + createHash('sha256').update(value).digest('base64url').slice(0, 27) + '"';

function matchesTag(ifNoneMatch, etag) {
  if (!ifNoneMatch) return false;
  const opaque = etag.replace(/^W\//, '');
  return ifNoneMatch.split(',').some((tag) => {
    const candidate = tag.trim();
    return candidate === '*' || candidate.replace(/^W\//, '') === opaque;
  });
}

// Send a body with content negotiation. `variants` may hold precompressed bodies.
function sendBody(req, res, status, headers, body, variants) {
  const encoding = chooseEncoding(req.headers['accept-encoding']);
  let payload = body;
  const responseHeaders = { ...headers, Vary: 'Accept-Encoding' };
  if (encoding && body.length >= minimumCompressedSize) {
    payload = variants?.[encoding] ?? compress(body, encoding);
    responseHeaders['Content-Encoding'] = encoding;
  }
  responseHeaders['Content-Length'] = payload.length;
  res.writeHead(status, responseHeaders).end(req.method === 'HEAD' ? undefined : payload);
}

module.exports = { chooseEncoding, compress, precompress, weakTag, matchesTag, sendBody, minimumCompressedSize };
