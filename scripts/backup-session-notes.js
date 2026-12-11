// Copies the live Session Notes database to a new file while the server keeps running.
// Usage: node scripts/backup-session-notes.js <destination.sqlite>
const { existsSync } = require('node:fs');
const { join, resolve } = require('node:path');
const { DatabaseSync } = require('node:sqlite');

const destination = process.argv[2];
if (!destination) {
  console.error('Usage: node scripts/backup-session-notes.js <destination.sqlite>');
  process.exit(2);
}
const source = process.env.SESSION_NOTES_DB_PATH || join(__dirname, '..', 'data', 'session-notes.sqlite');
if (!existsSync(source)) {
  console.error('No Session Notes database at ' + source + '.');
  process.exit(1);
}
const target = resolve(destination);
if (existsSync(target)) {
  console.error(target + ' already exists. Choose a new file name.');
  process.exit(1);
}
// Create the copy readable only by its owner, like the database itself.
process.umask(0o077);
const db = new DatabaseSync(source, { readOnly: true });
db.exec('PRAGMA busy_timeout = 5000');
// VACUUM INTO reads one consistent snapshot, so a save during the copy can't corrupt it.
db.prepare('VACUUM INTO ?').run(target);
db.close();
console.log('Backed up ' + source + ' to ' + target + '.');
