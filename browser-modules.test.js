const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const test = require('node:test');

// The server serves only the files it lists, so every module the page imports must be listed.
test('the server asset map lists every module app.js imports', () => {
  const server = readFileSync(join(__dirname, 'server.js'), 'utf8');
  const seen = new Set();
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    const source = readFileSync(join(__dirname, file), 'utf8');
    for (const [, imported] of source.matchAll(/from '\.\/([\w-]+\.js)'/g)) visit(imported);
  };
  visit('app.js');
  for (const file of seen) assert.ok(server.includes("['/" + file + "'"), file + ' is not in the asset map');
});
