#!/usr/bin/env node
// node packages/create-forma-theme/bin/create-forma-theme.js <folder> [--name "My Theme"]
//   [--author "Me"], from a Forma checkout: the new theme gets the checkout's SDK, packed into
//   its vendor/ folder (no registry, no sign-in).
import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

import { createTheme } from '../src/create.js';

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    name: { type: 'string' },
    id: { type: 'string' },
    author: { type: 'string' },
    help: { type: 'boolean', short: 'h' }
  }
});

if (values.help || positionals.length !== 1) {
  console.log(
    'Usage: create-forma-theme <folder> [--name "My Theme"] [--author "Me"], from a Forma checkout'
  );
  process.exit(values.help ? 0 : 1);
}

try {
  const theme = createTheme(positionals[0], values);
  const forma = fileURLToPath(new URL('../../..', import.meta.url));
  const npm = (...args) => execFileSync('npm', args, { cwd: forma, stdio: 'ignore' });
  npm('run', 'build', '--workspace', '@ramraiders/forma-sdk');
  mkdirSync(join(theme.dir, 'vendor'), { recursive: true });
  npm(
    'pack',
    '--workspace',
    '@ramraiders/forma-sdk',
    '--pack-destination',
    join(theme.dir, 'vendor')
  );
  const near = relative(process.cwd(), theme.dir) || '.';
  const where = near.startsWith('..') ? theme.dir : near;
  console.log(`Created ${theme.name} (${theme.id}) in ${where}. Next:

  cd ${where}
  npm install
  npm run dev`);
} catch (error) {
  console.error(`create-forma-theme: ${error instanceof Error ? error.message : String(error)}`);
  process.exit(1);
}
