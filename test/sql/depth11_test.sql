.bail on
.timer on
LOAD 'build/release/dggal_store.duckdb_extension';

.shell rm -rf /tmp/dggal_lvl11_test && mkdir -p /tmp/dggal_lvl11_test
SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

SELECT dggal_store_init('lvl11', '/tmp/dggal_lvl11_test', 'lvl11', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), 11, 5, 'Max Level 11 Test', '');

SELECT SUM(cells_written) AS cells_written
FROM dggal_store_import(
   'lvl11',
   'WITH src AS (
       SELECT dggal_store_info(''gebco'') AS info,
              LEAST(
                 dggal_get_level_from_ref_zone_area(dggal_store_info(''gebco'').dggrs, dggal_get_ref_zone_area(''IVEA9R'', 11)),
                 dggal_store_info(''gebco'').max_level
              ) AS src_lvl
    )
    SELECT sz.sub_idx, g.Elevation
    FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz
    CROSS JOIN src
    JOIN dggal_store_read(
       ''gebco'',
       level := LEAST(
          dggal_get_level_from_ref_zone_area(dggal_store_info(''gebco'').dggrs, dggal_get_ref_zone_area(''IVEA9R'', 11)),
          dggal_store_info(''gebco'').max_level
       ),
       bbox := [$ymin, $xmin, $ymax, $xmax]
    ) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, src.src_lvl, sz.lat, sz.lon)'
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
