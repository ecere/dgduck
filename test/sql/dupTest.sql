.timer on
LOAD 'build/release/dggal_store.duckdb_extension';

SELECT dggal_store_init('gebco', '/projects/DGGAL.hvds/ivea', 'gebco', NULL, NULL, NULL, NULL, NULL, NULL);

SELECT
   COUNT(*) AS total_l14,
   dggal_count_zones('IVEA3H', 14) AS expected_l14,
   COUNT(*) = dggal_count_zones('IVEA3H', 14) AS exact_match,
   MIN(Elevation) AS min_l14,
   MAX(Elevation) AS max_l14
FROM dggal_store_read('gebco', level := 14);

SELECT
   COUNT(*) AS total_l17,
   dggal_count_zones('IVEA3H', 17) AS expected_l17,
   COUNT(*) = dggal_count_zones('IVEA3H', 17) AS exact_match,
   MIN(Elevation) AS min_l17,
   MAX(Elevation) AS max_l17
FROM dggal_store_read('gebco');
