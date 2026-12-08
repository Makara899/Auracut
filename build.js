#!/usr/bin/env node
/**
 * AuraCut web bundle → www/
 * Copies the static app plus its vendored runtime into Capacitor's webDir.
 */
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.dirname(fileURLToPath(import.meta.url));
const out = path.join(root, 'www');

const ENTRIES = [
  'index.html',
  'styles.css',
  'app.js',
  'engine.js',
  'vendor/tailwind.js',
  'vendor/mp4-muxer.mjs',
];

async function copy(rel) {
  const src = path.join(root, rel);
  const dest = path.join(out, rel);
  await fs.mkdir(path.dirname(dest), { recursive: true });
  await fs.copyFile(src, dest);
  const { size } = await fs.stat(dest);
  return { rel, size };
}

async function main() {
  await fs.rm(out, { recursive: true, force: true });
  await fs.mkdir(out, { recursive: true });

  const results = [];
  for (const rel of ENTRIES) {
    try {
      results.push(await copy(rel));
    } catch (err) {
      console.error(`✗ missing asset: ${rel}`);
      throw err;
    }
  }

  // A tiny manifest helps cache-busting checks and debugging on device.
  const manifest = {
    name: 'AuraCut',
    version: '3.0.0',
    builtAt: new Date().toISOString(),
    files: results.map((r) => r.rel),
  };
  await fs.writeFile(path.join(out, 'build-manifest.json'), JSON.stringify(manifest, null, 2));

  const total = results.reduce((n, r) => n + r.size, 0);
  results.forEach((r) => console.log(`  ${r.rel.padEnd(26)} ${(r.size / 1024).toFixed(1)} kB`));
  console.log(`✓ www/ ready — ${results.length} files, ${(total / 1024).toFixed(1)} kB`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
