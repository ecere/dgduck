.bail on
.timer on
LOAD 'build/release/dggal_store.duckdb_extension';
--LOAD 'build/debug/dggal_store.duckdb_extension';

.shell rm -rf /tmp/dggal_lvl11_test && mkdir -p /tmp/dggal_lvl11_test
SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

SELECT dggal_store_init('lvl11', '/tmp/dggal_lvl11_test', 'lvl11', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), 11, 5, 'Max Level 11 Test', '');

SELECT SUM(cells_written) AS cells_written
FROM dggal_store_import(
   'lvl11',
   'SELECT x, y, Elevation FROM dggal_store_read(''gebco'', fields := [''Elevation''])'
);


SELECT
   ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) AS live_rss_after_import_mb,
   ROUND(regexp_extract(content, 'VmHWM:\s+(\d+)', 1)::BIGINT / 1024.0, 1) AS peak_rss_mb
FROM read_text('/proc/self/status');

SELECT dggal_store_rebuild_overviews('lvl11');

SELECT
   ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) AS live_rss_after_overviews_mb,
   ROUND(regexp_extract(content, 'VmHWM:\s+(\d+)', 1)::BIGINT / 1024.0, 1) AS peak_rss_mb
FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_lvl11_test
