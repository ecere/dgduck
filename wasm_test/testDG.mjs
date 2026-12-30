import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';
import * as duckdb from '@duckdb/duckdb-wasm';

const require = createRequire(import.meta.url);
const distDir = path.dirname(require.resolve('@duckdb/duckdb-wasm'));
const Worker = require('web-worker');

const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'application/wasm' });
  fs.createReadStream('./dggal.duckdb_extension.wasm').pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const { port } = server.address();

const worker = new Worker(pathToFileURL(path.join(distDir, 'duckdb-node-eh.worker.cjs')), { type: 'module' });
const db = new duckdb.AsyncDuckDB(new duckdb.VoidLogger(), worker);
await db.instantiate(path.join(distDir, 'duckdb-eh.wasm'));
await db.open({ allowUnsignedExtensions: true });

const conn = await db.connect();
await conn.query(`LOAD 'http://127.0.0.1:${port}/dggal.duckdb_extension.wasm';`);

const res = await conn.query(`
  SELECT
    dggal_get_zone_from_wgs84_point('ISEA3H', 9, 45.4215, -75.6972) AS zone_id,
    format('{:#x}', zone_id) AS zone_id_hex,
    dggal_get_zone_text_id('ISEA3H', zone_id) AS zid_text,
    dggal_get_zone_crs_centroid('ISEA3H', zone_id, 0) AS crs_centroid,
    round(dggal_get_zone_area('ISEA3H', zone_id) / 1e6, 4) AS area_km2;
`);
console.log(res.toArray().map((r) => r.toJSON()));

const patch = await conn.query(`
  SELECT sz.sub_idx, sz.zid_text, round(tpl.local_x, 4) AS local_x, round(tpl.local_y, 4) AS local_y
  FROM dggal_sub_zones('IVEA3H', 'A4-0-A', 4) sz
  JOIN dggal_patch_template('IVEA3H', 'A4-0-A', 4) tpl ON sz.sub_idx = tpl.sub_idx
  LIMIT 3;
`);
console.log(patch.toArray().map((r) => r.toJSON()));

await conn.close();
await db.terminate();
server.close();
process.exit(0);
