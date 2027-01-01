.timer on
.shell rm -rf data/imp_am_native
LOAD 'build/release/dggal_store.duckdb_extension';

SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);
SELECT dggal_store_init('dst_am1', 'data', 'imp_am_native', 'IVEA3H', 10, 14, 5, 'Import AM Native', 'Clipped antimeridian native import');

SELECT SUM(packages_written) AS packages_written,
       SUM(packets_written) AS packets_written,
       SUM(cells_written) AS cells_written
FROM dggal_store_import(
   'dst_am1',
   'SELECT zone_id, Elevation FROM dggal_store_read(''gebco'', level := 14, root_zone := $rz)',
   bbox := [-18.0, 178.0, -16.0, -178.0]
);

SELECT 'imported' AS src, COUNT(*) AS n, ROUND(MIN(Elevation), 2) AS min_elev, ROUND(MAX(Elevation), 2) AS max_elev, ROUND(AVG(Elevation), 2) AS avg_elev
FROM dggal_store_read('dst_am1', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])
UNION ALL
SELECT 'source' AS src, COUNT(*) AS n, ROUND(MIN(Elevation), 2) AS min_elev, ROUND(MAX(Elevation), 2) AS max_elev, ROUND(AVG(Elevation), 2) AS avg_elev
FROM dggal_store_read('gebco', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0]);

.timer on
.shell rm -rf data/imp_am_split /tmp/am_cells.parquet
LOAD 'build/release/dggal_store.duckdb_extension';

SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

COPY (
   SELECT zone_id, lon, lat, Elevation
   FROM dggal_store_read('gebco', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])
) TO '/tmp/am_cells.parquet';

SELECT dggal_store_init('dst_am2', 'data', 'imp_am_split', 'IVEA3H', 10, 14, 5, 'Import AM Split', '2-pass non-native antimeridian split');

SELECT SUM(packages_written) AS packages_written,
       SUM(packets_written) AS packets_written,
       SUM(cells_written) AS cells_written
FROM dggal_store_import(
   'dst_am2',
   'SELECT zone_id, Elevation FROM ''/tmp/am_cells.parquet'' WHERE lon BETWEEN $xmin AND $xmax AND lat BETWEEN $ymin AND $ymax',
   bbox := [-18.0, 178.0, -16.0, -178.0]
);

SELECT 'imported' AS src, COUNT(*) AS n, ROUND(MIN(Elevation), 2) AS min_elev, ROUND(MAX(Elevation), 2) AS max_elev, ROUND(AVG(Elevation), 2) AS avg_elev
FROM dggal_store_read('dst_am2', level := 14, bbox := [-18.0, 178.0, -16.0, -178.0])
UNION ALL
SELECT 'source' AS src, COUNT(*) AS n, ROUND(MIN(Elevation), 2) AS min_elev, ROUND(MAX(Elevation), 2) AS max_elev, ROUND(AVG(Elevation), 2) AS avg_elev
FROM '/tmp/am_cells.parquet';
