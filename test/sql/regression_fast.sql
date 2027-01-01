.bail on
.timer on
.shell rm -rf /tmp/dggal_reg_fast
.shell mkdir -p /tmp/dggal_reg_fast
-- LOAD 'build/debug/dggal_store.duckdb_extension';
LOAD 'build/release/dggal_store.duckdb_extension';

-- 1. Setup synthetic global stores (IVEA3H even & odd root levels)
SELECT dggal_store_init('reg_even', '/tmp/dggal_reg_fast', 'reg_even', 'IVEA3H', 3, 5, 2, 'Reg Even', 'Even root level');
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'reg_even',
   'SELECT sz.sub_idx, round(sz.lat * 100.0 + sz.lon, 4) AS val
    FROM dggal_sub_zones(''IVEA3H'', $rz, $depth) sz'
);

SELECT dggal_store_init('reg_odd', '/tmp/dggal_reg_fast', 'reg_odd', 'IVEA3H', 3, 6, 2, 'Reg Odd', 'Odd root level');
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'reg_odd',
   'SELECT sz.sub_idx, round(sz.lat * 100.0 + sz.lon, 4) AS val
    FROM dggal_sub_zones(''IVEA3H'', $rz, $depth) sz'
);

-- 2. Exact global deduplication (even & odd root levels + single root_zone filter)
SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA3H', 5) OR COUNT(*) != COUNT(DISTINCT zone_id)
   THEN error('FAIL: reg_even dedup mismatch')
   ELSE 'PASS: reg_even exact dedup (' || COUNT(*)::VARCHAR || ' zones)'
END AS status
FROM dggal_store_read('reg_even');

SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA3H', 6) OR COUNT(*) != COUNT(DISTINCT zone_id)
   THEN error('FAIL: reg_odd dedup mismatch')
   ELSE 'PASS: reg_odd exact dedup (' || COUNT(*)::VARCHAR || ' zones)'
END AS status
FROM dggal_store_read('reg_odd');

SET VARIABLE one_rz = (SELECT root_zone FROM dggal_store_list_roots('reg_even', level := 5, existing := true) LIMIT 1);

SELECT CASE
   WHEN COUNT(DISTINCT root_zone) != 1 OR MIN(root_zone) != getvariable('one_rz')
   THEN error('FAIL: root_zone filter leaked other roots')
   ELSE 'PASS: single root_zone filter (' || COUNT(*)::VARCHAR || ' cells)'
END AS status
FROM dggal_store_read('reg_even', root_zone := getvariable('one_rz'));

-- 3. All 4 import modes (packets/list, sub_idx, zone_id uint64, zone_id text)
SELECT dggal_store_init('imp_pkt', '/tmp/dggal_reg_fast', 'imp_pkt', 'IVEA3H', 3, 5, 2, 'Pkt', '');
SELECT dggal_store_init('imp_sub', '/tmp/dggal_reg_fast', 'imp_sub', 'IVEA3H', 3, 5, 2, 'Sub', '');
SELECT dggal_store_init('imp_u64', '/tmp/dggal_reg_fast', 'imp_u64', 'IVEA3H', 3, 5, 2, 'U64', '');
SELECT dggal_store_init('imp_txt', '/tmp/dggal_reg_fast', 'imp_txt', 'IVEA3H', 3, 5, 2, 'Txt', '');

SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'imp_pkt', 'SELECT val FROM dggal_store_read(''reg_even'', root_zone := $rz, packets := true)'
);
SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'imp_sub', 'SELECT sub_idx, val FROM dggal_store_read(''reg_even'', root_zone := $rz)'
);
SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'imp_u64', 'SELECT zone_id, val FROM dggal_store_read(''reg_even'', bbox := [$ymin, $xmin, $ymax, $xmax])'
);
SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'imp_txt', 'SELECT zid_text AS zone_id, val FROM dggal_store_read(''reg_even'', bbox := [$ymin, $xmin, $ymax, $xmax])'
);

WITH cmp AS (
   SELECT
      COUNT(*) AS n,
      SUM(CASE WHEN p.val IS NULL OR s.val IS NULL OR u.val IS NULL OR t.val IS NULL THEN 1 ELSE 0 END) AS nulls,
      SUM(CASE WHEN p.val != g.val OR s.val != g.val OR u.val != g.val OR t.val != g.val THEN 1 ELSE 0 END) AS diffs
   FROM dggal_store_read('reg_even') g
   JOIN dggal_store_read('imp_pkt') p USING (zone_id)
   JOIN dggal_store_read('imp_sub') s USING (zone_id)
   JOIN dggal_store_read('imp_u64') u USING (zone_id)
   JOIN dggal_store_read('imp_txt') t USING (zone_id)
)
SELECT CASE
   WHEN n != dggal_count_zones('IVEA3H', 5) OR nulls != 0 OR diffs != 0
   THEN error('FAIL: import mode mismatch')
   ELSE 'PASS: all 4 import modes bit-for-bit identical (' || n::VARCHAR || ' cells, 0 nulls)'
END AS status
FROM cmp;

-- 4. Area-matched Cross-DGGRS resampling (IVEA3H L6 -> IVEA9R L4 & HEALPix_NUNIQ L4) + polar/border bbox padding
SELECT dggal_store_init('x_ivea9r', '/tmp/dggal_reg_fast', 'x_ivea9r', 'IVEA9R', 2, 4, 2, 'Cross IVEA9R', '');
SELECT dggal_store_init('x_hpx', '/tmp/dggal_reg_fast', 'x_hpx', 'HEALPix_NUNIQ', 2, 4, 2, 'Cross HPX', '');

SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'x_ivea9r',
   'SELECT sz.sub_idx, g.val
    FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz
    JOIN dggal_store_read(''reg_odd'', bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(''IVEA3H'', 6, sz.lat, sz.lon)'
);

SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'x_hpx',
   'SELECT sz.sub_idx, g.val
    FROM dggal_sub_zones(''HEALPix_NUNIQ'', $rz, $depth) sz
    JOIN dggal_store_read(''reg_odd'', bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(''IVEA3H'', 6, sz.lat, sz.lon)'
);

SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA9R', 4) OR COUNT(val) != COUNT(*)
   THEN error('FAIL: x_ivea9r polar/border bbox cells missing')
   ELSE 'PASS: x_ivea9r cross-DGGRS 0 nulls (' || COUNT(*)::VARCHAR || ' cells)'
END AS status
FROM dggal_store_read('x_ivea9r');

SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('HEALPix_NUNIQ', 4) OR COUNT(val) != COUNT(*)
   THEN error('FAIL: x_hpx polar/border bbox cells missing')
   ELSE 'PASS: x_hpx cross-DGGRS 0 nulls (' || COUNT(*)::VARCHAR || ' cells)'
END AS status
FROM dggal_store_read('x_hpx');

-- 5. Antimeridian bbox read/import/overviews + sparse NULL skipping
SELECT dggal_store_init('am_dst', '/tmp/dggal_reg_fast', 'am_dst', 'IVEA3H', 3, 5, 2, 'AM', '');
SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'am_dst',
   'SELECT zone_id, val FROM dggal_store_read(''reg_even'', bbox := [-20.0, 175.0, 20.0, -175.0])'
);
SELECT dggal_store_rebuild_overviews('am_dst');

SELECT CASE
   WHEN COUNT(*) = 0
        OR COUNT(*) FILTER (WHERE lon > 175.0) = 0
        OR COUNT(*) FILTER (WHERE lon < -175.0) = 0
   THEN error('FAIL: antimeridian import missing east or west side')
   ELSE 'PASS: antimeridian read/import/overviews (' || COUNT(*)::VARCHAR || ' cells across +/-180)'
END AS status
FROM dggal_store_read('am_dst');

SELECT dggal_store_init('sparse_dst', '/tmp/dggal_reg_fast', 'sparse_dst', 'IVEA3H', 3, 5, 2, 'Sparse', '');
SELECT SUM(cells_written) > 0 AS ok FROM dggal_store_import(
   'sparse_dst',
   'SELECT sub_idx, CASE WHEN sz.lat > 60.0 THEN g.val ELSE NULL END AS val
    FROM dggal_sub_zones(''IVEA3H'', $rz, $depth) sz
    JOIN dggal_store_read(''reg_even'', root_zone := $rz) g USING (sub_idx)'
);

SELECT CASE
   WHEN COUNT(*) >= dggal_count_zones('IVEA3H', 5)
        OR COUNT(val) = 0
        OR COUNT(*) - COUNT(val) = 0
   THEN error('FAIL: sparse NULL handling broken')
   ELSE 'PASS: sparse store skipped empty roots (' || COUNT(*)::VARCHAR || ' rows, ' || COUNT(val)::VARCHAR || ' non-null)'
END AS status
FROM dggal_store_read('sparse_dst');

.shell rm -rf /tmp/dggal_reg_fast
