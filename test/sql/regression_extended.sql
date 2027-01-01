.bail on
.timer on
.shell rm -rf /tmp/dggal_reg_ext
.shell mkdir -p /tmp/dggal_reg_ext
LOAD 'build/release/dggal_store.duckdb_extension';
LOAD raster;

SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

-- ============================================================================
-- 1. Level 14 Full-Globe Read: exact count, 0 duplicates, MIN/MAX, speed
-- ============================================================================
SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA3H', 14)
        OR COUNT(DISTINCT zone_id) != COUNT(*)
        OR COUNT(Elevation) != COUNT(*)
   THEN error('FAIL: Ext 1 GEBCO L14 count/dedup/null mismatch')
   ELSE 'PASS: Ext 1 GEBCO L14 exact (' || COUNT(*)::VARCHAR || ' cells, min=' || round(MIN(Elevation), 2)::VARCHAR || ', max=' || round(MAX(Elevation), 2)::VARCHAR || ')'
END AS status
FROM dggal_store_read('gebco', level := 14);

-- ============================================================================
-- 2a. Level 17 Packets Read (1.296B raw cells): standalone timing
-- ============================================================================
SELECT CASE
   WHEN SUM(len(Elevation)) < dggal_count_zones('IVEA3H', 17)
        OR round(MIN(list_min(Elevation)), 4) != -10944.5281
        OR round(MAX(list_max(Elevation)), 4) != 8604.3195
   THEN error('FAIL: Ext 2a GEBCO L17 packets read mismatch')
   ELSE 'PASS: Ext 2a GEBCO L17 packets (' || SUM(len(Elevation))::VARCHAR || ' raw cells)'
END AS status
FROM dggal_store_read('gebco', packets := true);

-- ============================================================================
-- 2b. Level 17 Deduplicated Read (1.291B unique cells): standalone timing (~11s)
-- ============================================================================
SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA3H', 17)
        OR COUNT(Elevation) != COUNT(*)
        OR round(MIN(Elevation), 4) != -10944.5281
        OR round(MAX(Elevation), 4) != 8604.3195
   THEN error('FAIL: Ext 2b GEBCO L17 deduplicated count/min/max mismatch')
   ELSE 'PASS: Ext 2b GEBCO L17 exact dedup (' || COUNT(*)::VARCHAR || ' cells, min=' || round(MIN(Elevation), 2)::VARCHAR || ', max=' || round(MAX(Elevation), 2)::VARCHAR || ')'
END AS status
FROM dggal_store_read('gebco');

-- ============================================================================
-- 3. Antimeridian Native Bbox Read + Import + Overview Rebuild + Exact Clipping
--    (Guards against missing cells in the middle of [-18, 178, -16, -178])
-- ============================================================================
SELECT dggal_store_init('ext_am', '/tmp/dggal_reg_ext', 'ext_am', 'IVEA3H', 10, 14, 5, 'Ext AM', 'Antimeridian L14');
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'ext_am',
   'SELECT zone_id, Elevation FROM dggal_store_read(''gebco'', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])'
);
SELECT dggal_store_rebuild_overviews('ext_am');

WITH src AS (
   SELECT zone_id, Elevation
   FROM dggal_store_read('gebco', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])
),
dst AS (
   SELECT zone_id, Elevation, lon
   FROM dggal_store_read('ext_am', level := 14)
),
ovw AS (
   SELECT COUNT(*) AS ovw_cnt
   FROM dggal_store_read('ext_am', level := 11)
)
SELECT CASE
   WHEN (SELECT COUNT(*) FROM src s LEFT JOIN dst d USING (zone_id) WHERE d.zone_id IS NULL) != 0
        OR (SELECT COUNT(*) FROM dst WHERE lon > 179.9) = 0
        OR (SELECT COUNT(*) FROM dst WHERE lon < -179.9) = 0
        OR (SELECT ovw_cnt FROM ovw) = 0
   THEN error('FAIL: Ext 3 antimeridian missing cells across +/-180 or broken overviews')
   ELSE 'PASS: Ext 3 antimeridian + overviews exact (' || (SELECT COUNT(*)::VARCHAR FROM dst) || ' L14 cells, ' || (SELECT ovw_cnt::VARCHAR FROM ovw) || ' L11 overview cells)'
END AS status;

-- ============================================================================
-- 4. Explicit Antimeridian Split SQL (UNION ALL across +180 / -180) + Clipping
--    (Guards against searchString("dggal_store_read") split_am logic)
-- ============================================================================
SELECT dggal_store_init('ext_am_split', '/tmp/dggal_reg_ext', 'ext_am_split', 'IVEA3H', 10, 14, 5, 'Ext AM Split', '');
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'ext_am_split',
   'SELECT zone_id, Elevation FROM dggal_store_read(''gebco'', level := 14, bbox := [-18.0, 178.0, -16.0, 180.0])
    UNION ALL
    SELECT zone_id, Elevation FROM dggal_store_read(''gebco'', level := 14, bbox := [-18.0, -180.0, -16.0, -178.0])'
);

WITH src AS (
   SELECT zone_id
   FROM dggal_store_read('gebco', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])
),
dst AS (
   SELECT zone_id, lon
   FROM dggal_store_read('ext_am_split', level := 14)
)
SELECT CASE
   WHEN (SELECT COUNT(*) FROM src s LEFT JOIN dst d USING (zone_id) WHERE d.zone_id IS NULL) != 0
        OR (SELECT COUNT(*) FROM dst WHERE lon > 179.9) = 0
        OR (SELECT COUNT(*) FROM dst WHERE lon < -179.9) = 0
   THEN error('FAIL: Ext 4 explicit antimeridian split import missing cells')
   ELSE 'PASS: Ext 4 explicit antimeridian split exact (' || (SELECT COUNT(*)::VARCHAR FROM dst) || ' cells)'
END AS status;

-- ============================================================================
-- 5. Cross-DGGRS Resampling (IVEA3H L13 -> IVEA9R & HEALPix_NUNIQ)
--    (Guards against border sub-zone footprint clipping & polar span bugs)
-- ============================================================================
SELECT dggal_store_init(
   'ext_ivea9r', '/tmp/dggal_reg_ext', 'ext_ivea9r', 'IVEA9R',
   dggal_get_64k_depth('IVEA9R'),
   dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area(dggal_store_info('gebco').dggrs, 13)),
   5, 'Ext IVEA9R', ''
);
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'ext_ivea9r',
   'WITH src AS (SELECT dggal_store_info(''gebco'') AS info)
    SELECT sz.sub_idx, g.Elevation
    FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz
    CROSS JOIN src
    JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)'
);

SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('IVEA9R', dggal_store_info('ext_ivea9r').max_level)
        OR COUNT(Elevation) != COUNT(*)
   THEN error('FAIL: Ext 5a IVEA9R missing border/polar cells (' || (COUNT(*) - COUNT(Elevation))::VARCHAR || ' nulls)')
   ELSE 'PASS: Ext 5a cross-DGGRS IVEA9R L' || dggal_store_info('ext_ivea9r').max_level::VARCHAR || ' exact (' || COUNT(*)::VARCHAR || ' cells, 0 nulls)'
END AS status
FROM dggal_store_read('ext_ivea9r');

SELECT dggal_store_init(
   'ext_hpx', '/tmp/dggal_reg_ext', 'ext_hpx', 'HEALPix_NUNIQ',
   dggal_get_64k_depth('HEALPix_NUNIQ'),
   dggal_get_level_from_ref_zone_area('HEALPix_NUNIQ', dggal_get_ref_zone_area(dggal_store_info('gebco').dggrs, 13)),
   5, 'Ext HPX', ''
);
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'ext_hpx',
   'WITH src AS (SELECT dggal_store_info(''gebco'') AS info)
    SELECT sz.sub_idx, g.Elevation
    FROM dggal_sub_zones(''HEALPix_NUNIQ'', $rz, $depth) sz
    CROSS JOIN src
    JOIN dggal_store_read(''gebco'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(src.info.dggrs, 13, sz.lat, sz.lon)'
);

SELECT CASE
   WHEN COUNT(*) != dggal_count_zones('HEALPix_NUNIQ', dggal_store_info('ext_hpx').max_level)
        OR COUNT(Elevation) != COUNT(*)
   THEN error('FAIL: Ext 5b HEALPix_NUNIQ missing border/polar cells (' || (COUNT(*) - COUNT(Elevation))::VARCHAR || ' nulls)')
   ELSE 'PASS: Ext 5b cross-DGGRS HEALPix_NUNIQ L' || dggal_store_info('ext_hpx').max_level::VARCHAR || ' exact (' || COUNT(*)::VARCHAR || ' cells, 0 nulls)'
END AS status
FROM dggal_store_read('ext_hpx');


-- ============================================================================
-- 6. Sparse Land-Only COG Import + Overview Rebuild (gebco-cog.tiff -> IVEA3H L14)
--    (Guards against empty-root packet writes, NULL preservation, & overviews)
-- ============================================================================
SELECT dggal_store_init('ext_cog_land', '/tmp/dggal_reg_ext', 'ext_cog_land', 'IVEA3H', 10, 14, 5, 'COG Land', '');
SELECT SUM(cells_written) > 0 AS ok
FROM dggal_store_import(
   'ext_cog_land',
   'SELECT list_transform(
       RT_CoordValues(''gebco-cog.tiff'', 0, $lons, $lats, -99999.0),
       lambda v : CASE WHEN v > 0 THEN v ELSE NULL END
    ) AS Elevation'
);
SELECT dggal_store_rebuild_overviews('ext_cog_land');

SELECT CASE
   WHEN COUNT(*) >= dggal_count_zones('IVEA3H', 14)
        OR COUNT(Elevation) < 13900000
        OR COUNT(*) - COUNT(Elevation) = 0
        OR (SELECT COUNT(*) FROM dggal_store_read('ext_cog_land', level := 11)) = 0
   THEN error('FAIL: Ext 6 sparse COG land import or overviews broken')
   ELSE 'PASS: Ext 6 sparse COG land + overviews (' || COUNT(*)::VARCHAR || ' total rows, ' || COUNT(Elevation)::VARCHAR || ' land cells)'
END AS status
FROM dggal_store_read('ext_cog_land', level := 14);

-- ============================================================================
-- 7. Peak RSS Check
-- ============================================================================
SELECT ROUND(regexp_extract(content, 'VmHWM:\s+(\d+)', 1)::BIGINT / 1024.0, 1) AS peak_rss_mb
FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_reg_ext
