.bail on
LOAD 'build/release/dggal_store.duckdb_extension';

SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

CREATE TEMP TABLE rss_log (step VARCHAR, rss_mb DOUBLE);

-- ============================================================================
-- 1. Multi-pass dggal_store_read stability (4 x 47.83M rows)
-- ============================================================================
SELECT COUNT(*) FROM dggal_store_read('gebco', level := 14);
INSERT INTO rss_log SELECT 'read_pass_1', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT COUNT(*) FROM dggal_store_read('gebco', level := 14);
INSERT INTO rss_log SELECT 'read_pass_2', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT COUNT(*) FROM dggal_store_read('gebco', level := 14);
INSERT INTO rss_log SELECT 'read_pass_3', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT COUNT(*) FROM dggal_store_read('gebco', level := 14);
INSERT INTO rss_log SELECT 'read_pass_4', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

-- ============================================================================
-- 2. 4-pass fresh-store dggal_store_import ONLY (4 x 47.83M cells)
-- ============================================================================
.shell rm -rf /tmp/dggal_leak_chk && mkdir -p /tmp/dggal_leak_chk
SELECT dggal_store_init('imp1', '/tmp/dggal_leak_chk', 'imp1', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)), 5, 'Import Check 1', '');
SELECT SUM(cells_written) FROM dggal_store_import('imp1', 'WITH src AS (SELECT dggal_store_info(''gebco'') AS info) SELECT sz.sub_idx, g.Elevation FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz CROSS JOIN src JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)');
INSERT INTO rss_log SELECT 'import_pass_1', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_leak_chk && mkdir -p /tmp/dggal_leak_chk
SELECT dggal_store_init('imp2', '/tmp/dggal_leak_chk', 'imp2', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)), 5, 'Import Check 2', '');
SELECT SUM(cells_written) FROM dggal_store_import('imp2', 'WITH src AS (SELECT dggal_store_info(''gebco'') AS info) SELECT sz.sub_idx, g.Elevation FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz CROSS JOIN src JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)');
INSERT INTO rss_log SELECT 'import_pass_2', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_leak_chk && mkdir -p /tmp/dggal_leak_chk
SELECT dggal_store_init('imp3', '/tmp/dggal_leak_chk', 'imp3', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)), 5, 'Import Check 3', '');
SELECT SUM(cells_written) FROM dggal_store_import('imp3', 'WITH src AS (SELECT dggal_store_info(''gebco'') AS info) SELECT sz.sub_idx, g.Elevation FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz CROSS JOIN src JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)');
INSERT INTO rss_log SELECT 'import_pass_3', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_leak_chk && mkdir -p /tmp/dggal_leak_chk
SELECT dggal_store_init('imp4', '/tmp/dggal_leak_chk', 'imp4', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)), 5, 'Import Check 4', '');
SELECT SUM(cells_written) FROM dggal_store_import('imp4', 'WITH src AS (SELECT dggal_store_info(''gebco'') AS info) SELECT sz.sub_idx, g.Elevation FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz CROSS JOIN src JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)');
INSERT INTO rss_log SELECT 'import_pass_4', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

-- ============================================================================
-- 3. 4-pass dggal_store_rebuild_overviews ONLY (reusing imp4 store)
-- ============================================================================
SELECT dggal_store_rebuild_overviews('imp4');
INSERT INTO rss_log SELECT 'overview_pass_1', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT dggal_store_rebuild_overviews('imp4');
INSERT INTO rss_log SELECT 'overview_pass_2', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT dggal_store_rebuild_overviews('imp4');
INSERT INTO rss_log SELECT 'overview_pass_3', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

SELECT dggal_store_rebuild_overviews('imp4');
INSERT INTO rss_log SELECT 'overview_pass_4', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_leak_chk

SELECT * FROM rss_log;

SELECT
   CASE
      WHEN ((SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'read_pass_%') - (SELECT MIN(rss_mb) FROM rss_log WHERE step LIKE 'read_pass_%')) <= 15.0
       AND (SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'import_pass_%') <= 750.0
       AND (SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'overview_pass_%') <= 750.0
      THEN 'PASS: 4-pass VmRSS bounded (read max: ' ||
           (SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'read_pass_%') || ' MB, import max: ' ||
           (SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'import_pass_%') || ' MB, overview max: ' ||
           (SELECT MAX(rss_mb) FROM rss_log WHERE step LIKE 'overview_pass_%') || ' MB)'
      ELSE ERROR('FAIL: VmRSS exceeded steady-state ceiling!')
   END AS status;
