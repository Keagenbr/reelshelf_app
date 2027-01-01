// Runs wrangler with the database id taken from the D1_DATABASE_ID environment variable.
// Wrangler cannot read variables inside wrangler.toml, so this writes a temporary copy with the
// id filled in, runs the command with it, and removes the copy afterwards.
//
//   npm run deploy
//   npm run db -- --file=schema.sql

import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const server = join(dirname(fileURLToPath(import.meta.url)), '..');
const stop = (message) => {
  console.error(message);
  process.exit(1);
};

// server/.env is optional; a variable already set in the shell or build system wins over it.
const envFile = join(server, '.env');
if (existsSync(envFile)) process.loadEnvFile(envFile);

const id = (process.env.D1_DATABASE_ID ?? '').trim();
if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id)) {
  stop('Set D1_DATABASE_ID to your database id (in server/.env or as an environment variable).');
}

// Wrangler is started through Node itself, which works the same on Windows, macOS and Linux.
const wrangler = join(server, 'node_modules', 'wrangler', 'bin', 'wrangler.js');
if (!existsSync(wrangler)) stop('Wrangler is not installed. Run: npm install');

// The copy sits next to wrangler.toml so that "src" and "public" still resolve.
const generated = join(server, 'wrangler.generated.toml');
writeFileSync(generated, readFileSync(join(server, 'wrangler.toml'), 'utf8').replace('${D1_DATABASE_ID}', id));
let status = 1;
try {
  const run = spawnSync(process.execPath, [wrangler, ...process.argv.slice(2), '--config', generated], {
    cwd: server,
    stdio: 'inherit',
  });
  status = run.status ?? 1;
} finally {
  rmSync(generated, { force: true });
}
process.exit(status);
