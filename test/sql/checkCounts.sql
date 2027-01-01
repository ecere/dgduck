LOAD 'build/release/dggal_store.duckdb_extension';

WITH specs(dggrs, max_level, expected_l0, expected_max) AS (
   VALUES
      -- HEALPix (max 30: 12 * 4^30)
      ('HEALPix',          30, 12::UBIGINT, 13835058055282163712::UBIGINT),
      ('HEALPix_NUNIQ', 30, 12::UBIGINT, 13835058055282163712::UBIGINT),

      -- GGG (max 30: (2^64 + 8)/3)
      ('GNOSISGlobalGrid', 30,  8::UBIGINT,  6148914691236517208::UBIGINT),

      -- rHEALPix (max 19: 6 * 9^19)
      ('rHEALPix',         19,  6::UBIGINT,  8105110306037952534::UBIGINT),

      -- RI9R: Aperture 9 / 10-root (max 19: 10 * 9^19)
      ('ISEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),
      ('IVEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),
      ('RTEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),

      -- RI4R: Aperture 4 / 10-root (max 30: 10 * 4^30)
      ('ISEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),
      ('IVEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),
      ('RTEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),

      -- RI3H: Aperture 3 / 10-root + 2 (max 38: 10 * 3^38 + 2)
      ('ISEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),
      ('IVEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),
      ('RTEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),

      -- RI7H: Aperture 7 / 10-root + 2 (max 21: 10 * 7^21 + 2)
      ('ISEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),
      ('IVEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),
      ('RTEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),

      -- Z7: Aperture 7 / 10-root + 2 (max 21: 10 * 7^21 + 2)
      ('ISEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT),
      ('IVEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT),
      ('RTEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT)
),
checks AS (
   SELECT dggrs, -1 AS level, dggal_count_zones(dggrs, -1) AS actual, 0::UBIGINT AS expected FROM specs
   UNION ALL
   SELECT dggrs,  0 AS level, dggal_count_zones(dggrs,  0) AS actual, expected_l0 AS expected FROM specs
   UNION ALL
   SELECT dggrs, max_level, dggal_count_zones(dggrs, max_level), expected_max FROM specs
   UNION ALL
   SELECT dggrs, max_level + 1, dggal_count_zones(dggrs, max_level + 1), 0::UBIGINT FROM specs
)
SELECT * FROM checks
WHERE actual IS DISTINCT FROM expected;


WITH specs(dggrs, max_depth, expected_z1_max, expected_z2_max) AS (
   VALUES
      -- HEALPix (max 31: 4^31)
      ('HEALPix',          31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
      ('HEALPix_NUNIQ', 31, 4611686018427387904::UBIGINT, 4611686018427387904::UBIGINT),

      -- GGG: polar vs. non-polar (max 31)
      ('GNOSISGlobalGrid', 31,  3074457345618258603::UBIGINT,  4611686018427387904::UBIGINT),

      -- rHEALPix (max 20: 9^20)
      ('rHEALPix',         20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),

      -- RI9R (max 20: 9^20)
      ('ISEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
      ('IVEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
      ('RTEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),

      -- RI4R (max 31: 4^31)
      ('ISEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
      ('IVEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
      ('RTEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),

      -- RI3H: pentagon vs. hexagon (max 40)
      ('ISEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),
      ('IVEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),
      ('RTEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),

      -- RI7H: pentagon vs. hexagon (max 22)
      ('ISEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
      ('IVEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
      ('RTEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),

      -- Z7: pentagon vs. hexagon (max 22)
      ('ISEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
      ('IVEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
      ('RTEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT)
),
zones AS (
   SELECT
      s.*,
      dggal_list_zones(s.dggrs, 0)[1]  AS z1,
      dggal_list_zones(s.dggrs, 2)[15] AS z2
   FROM specs s
),
checks AS (
   -- Negative depth (-1 -> 0)
   SELECT dggrs, 'z1' AS kind, dggal_get_zone_text_id(dggrs, z1) AS zone_id, -1 AS depth,
          dggal_count_sub_zones(dggrs, z1, -1) AS actual, 0::UBIGINT AS expected FROM zones
   UNION ALL
   -- Depth 0 (-> 1)
   SELECT dggrs, 'z1', dggal_get_zone_text_id(dggrs, z1), 0,
          dggal_count_sub_zones(dggrs, z1, 0), 1::UBIGINT FROM zones
   UNION ALL
   SELECT dggrs, 'z2', dggal_get_zone_text_id(dggrs, z2), 0,
          dggal_count_sub_zones(dggrs, z2, 0), 1::UBIGINT FROM zones
   UNION ALL
   -- Max valid depth
   SELECT dggrs, 'z1', dggal_get_zone_text_id(dggrs, z1), max_depth,
          dggal_count_sub_zones(dggrs, z1, max_depth), expected_z1_max FROM zones
   UNION ALL
   SELECT dggrs, 'z2', dggal_get_zone_text_id(dggrs, z2), max_depth,
          dggal_count_sub_zones(dggrs, z2, max_depth), expected_z2_max FROM zones
   UNION ALL
   -- Overflow depth (max_depth + 1 -> 0)
   SELECT dggrs, 'z1', dggal_get_zone_text_id(dggrs, z1), max_depth + 1,
          dggal_count_sub_zones(dggrs, z1, max_depth + 1), 0::UBIGINT FROM zones
   UNION ALL
   SELECT dggrs, 'z2', dggal_get_zone_text_id(dggrs, z2), max_depth + 1,
          dggal_count_sub_zones(dggrs, z2, max_depth + 1), 0::UBIGINT FROM zones
)
SELECT * FROM checks
WHERE actual IS DISTINCT FROM expected;

SELECT
   dggrs,
   max_level,
   dggal_count_zones(dggrs, max_level) AS total_max,
   12::UBIGINT * dggal_count_sub_zones(dggrs, dggal_list_zones(dggrs, 0)[1], max_level) - shared_boundary AS sum_from_l0
FROM (VALUES
   ('ISEA3H',    38, 11622614680::UBIGINT), -- 10 * 3^19 + 10
   ('IVEA3H',    38, 11622614680::UBIGINT),
   ('RTEA3H',    38, 11622614680::UBIGINT),
   ('ISEA7H',    21, 14123762460::UBIGINT), -- 50 * 7^10 + 10
   ('IVEA7H',    21, 14123762460::UBIGINT),
   ('RTEA7H',    21, 14123762460::UBIGINT),
   ('ISEA7H_Z7', 21, 14123762460::UBIGINT),
   ('IVEA7H_Z7', 21, 14123762460::UBIGINT),
   ('RTEA7H_Z7', 21, 14123762460::UBIGINT)
) AS t(dggrs, max_level, shared_boundary)
WHERE total_max IS DISTINCT FROM sum_from_l0;
