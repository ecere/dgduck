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
  fs.createReadStream('./dggal_store.duckdb_extension.wasm').pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const { port } = server.address();

const worker = new Worker(pathToFileURL(path.join(distDir, 'duckdb-node-eh.worker.cjs')), { type: 'module' });
const db = new duckdb.AsyncDuckDB(new duckdb.VoidLogger(), worker);
await db.instantiate(path.join(distDir, 'duckdb-eh.wasm'));
await db.open({ allowUnsignedExtensions: true });

const conn = await db.connect();
await conn.query(`LOAD 'http://127.0.0.1:${port}/dggal_store.duckdb_extension.wasm';`);

const res = await conn.query(`
  SELECT
    dggal_get_zone_text_id('ISEA3H', dggal_get_zone_from_wgs84_point('ISEA3H', 9, 45.4215, -75.6972)) AS zid,
    dggal_store_init('demo', 'data', 'elev', 'IVEA3H', 10, 14, 5, 'Elevation', 'Node test') AS init_ok;
`);
console.log(res.toArray().map((r) => r.toJSON()));

await conn.close();
await db.terminate();
server.close();
process.exit(0);
