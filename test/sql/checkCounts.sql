LOAD 'build/release/dggal_store.duckdb_extension';

-- 1. dggal_count_zones bounds & exact counts
SET VARIABLE q1 = (
   WITH specs(dggrs, max_level, expected_l0, expected_max) AS (
      VALUES
         ('HEALPix',          30, 12::UBIGINT, 13835058055282163712::UBIGINT),
         ('HEALPix_NUNIQ',    30, 12::UBIGINT, 13835058055282163712::UBIGINT),
         ('GNOSISGlobalGrid', 30,  8::UBIGINT,  6148914691236517208::UBIGINT),
         ('rHEALPix',         19,  6::UBIGINT,  8105110306037952534::UBIGINT),
         ('ISEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),
         ('IVEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),
         ('RTEA9R',           19, 10::UBIGINT, 13508517176729920890::UBIGINT),
         ('ISEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),
         ('IVEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),
         ('RTEA4R',           30, 10::UBIGINT, 11529215046068469760::UBIGINT),
         ('ISEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),
         ('IVEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),
         ('RTEA3H',           38, 12::UBIGINT, 13508517176729920892::UBIGINT),
         ('ISEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),
         ('IVEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),
         ('RTEA7H',           21, 12::UBIGINT,  5585458640832840072::UBIGINT),
         ('ISEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT),
         ('IVEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT),
         ('RTEA7H_Z7',        21, 12::UBIGINT,  5585458640832840072::UBIGINT)
   )
   SELECT string_agg(format(
      'SELECT dggrs, level, actual, expected,
              CASE WHEN actual IS DISTINCT FROM expected
                   THEN error(''FAIL: count_zones mismatch for '' || dggrs || '' level='' || level::VARCHAR)
                   ELSE ''PASS'' END AS status
       FROM (VALUES
         (''{0}'', -1, dggal_count_zones(''{0}'', -1), 0::UBIGINT),
         (''{0}'', 0, dggal_count_zones(''{0}'', 0), {2}::UBIGINT),
         (''{0}'', {1}, dggal_count_zones(''{0}'', {1}), {3}::UBIGINT),
         (''{0}'', {1} + 1, dggal_count_zones(''{0}'', {1} + 1), 0::UBIGINT)
       ) AS c(dggrs, level, actual, expected)',
      dggrs, max_level, expected_l0, expected_max
   ), ' UNION ALL ')
   FROM specs
);
FROM query(getvariable('q1'));
SELECT 'PASS: all 76 dggal_count_zones checks matched' AS summary;

-- 2. dggal_count_sub_zones bounds & exact counts
SET VARIABLE q2 = (
   WITH specs(dggrs, max_depth, expected_z1_max, expected_z2_max) AS (
      VALUES
         ('HEALPix',          31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
         ('HEALPix_NUNIQ',    31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
         ('GNOSISGlobalGrid', 31,  3074457345618258603::UBIGINT,  4611686018427387904::UBIGINT),
         ('rHEALPix',         20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
         ('ISEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
         ('IVEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
         ('RTEA9R',           20, 12157665459056928801::UBIGINT, 12157665459056928801::UBIGINT),
         ('ISEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
         ('IVEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
         ('RTEA4R',           31,  4611686018427387904::UBIGINT,  4611686018427387904::UBIGINT),
         ('ISEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),
         ('IVEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),
         ('RTEA3H',           40, 10131387885453094336::UBIGINT, 12157665462543713203::UBIGINT),
         ('ISEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
         ('IVEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
         ('RTEA7H',           22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
         ('ISEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
         ('IVEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT),
         ('RTEA7H_Z7',        22,  3258184208800262326::UBIGINT,  3909821050560314791::UBIGINT)
   )
   SELECT string_agg(format(
      'SELECT dggrs, kind, zone_id, depth, actual, expected,
              CASE WHEN actual IS DISTINCT FROM expected
                   THEN error(''FAIL: count_sub_zones mismatch for '' || dggrs || '' '' || kind || '' depth='' || depth::VARCHAR)
                   ELSE ''PASS'' END AS status
       FROM (
         WITH z AS (SELECT dggal_list_zones(''{0}'', 0)[1] AS z1, dggal_list_zones(''{0}'', 2)[15] AS z2)
         SELECT ''{0}'' AS dggrs, ''z1'' AS kind, dggal_get_zone_text_id(''{0}'', z1) AS zone_id, -1 AS depth, dggal_count_sub_zones(''{0}'', z1, -1) AS actual, 0::UBIGINT AS expected FROM z
         UNION ALL SELECT ''{0}'', ''z1'', dggal_get_zone_text_id(''{0}'', z1), 0, dggal_count_sub_zones(''{0}'', z1, 0), 1::UBIGINT FROM z
         UNION ALL SELECT ''{0}'', ''z2'', dggal_get_zone_text_id(''{0}'', z2), 0, dggal_count_sub_zones(''{0}'', z2, 0), 1::UBIGINT FROM z
         UNION ALL SELECT ''{0}'', ''z1'', dggal_get_zone_text_id(''{0}'', z1), {1}, dggal_count_sub_zones(''{0}'', z1, {1}), {2}::UBIGINT FROM z
         UNION ALL SELECT ''{0}'', ''z2'', dggal_get_zone_text_id(''{0}'', z2), {1}, dggal_count_sub_zones(''{0}'', z2, {1}), {3}::UBIGINT FROM z
         UNION ALL SELECT ''{0}'', ''z1'', dggal_get_zone_text_id(''{0}'', z1), {1} + 1, dggal_count_sub_zones(''{0}'', z1, {1} + 1), 0::UBIGINT FROM z
         UNION ALL SELECT ''{0}'', ''z2'', dggal_get_zone_text_id(''{0}'', z2), {1} + 1, dggal_count_sub_zones(''{0}'', z2, {1} + 1), 0::UBIGINT FROM z
       )',
      dggrs, max_depth, expected_z1_max, expected_z2_max
   ), ' UNION ALL ')
   FROM specs
);
FROM query(getvariable('q2'));
SELECT 'PASS: all 133 dggal_count_sub_zones checks matched' AS summary;

-- 3. Pentagonal shared-boundary reconciliation
SET VARIABLE q3 = (
   WITH t(dggrs, max_level, shared_boundary) AS (
      VALUES
         ('ISEA3H',    38, 11622614680::UBIGINT),
         ('IVEA3H',    38, 11622614680::UBIGINT),
         ('RTEA3H',    38, 11622614680::UBIGINT),
         ('ISEA7H',    21, 14123762460::UBIGINT),
         ('IVEA7H',    21, 14123762460::UBIGINT),
         ('RTEA7H',    21, 14123762460::UBIGINT),
         ('ISEA7H_Z7', 21, 14123762460::UBIGINT),
         ('IVEA7H_Z7', 21, 14123762460::UBIGINT),
         ('RTEA7H_Z7', 21, 14123762460::UBIGINT)
   )
   SELECT string_agg(format(
      'SELECT ''{0}'' AS dggrs, {1} AS max_level, total_max, sum_from_l0,
              CASE WHEN total_max IS DISTINCT FROM sum_from_l0
                   THEN error(''FAIL: boundary reconciliation mismatch for '' || ''{0}'')
                   ELSE ''PASS'' END AS status
       FROM (
          SELECT dggal_count_zones(''{0}'', {1}) AS total_max,
                 12::UBIGINT * dggal_count_sub_zones(''{0}'', dggal_list_zones(''{0}'', 0)[1], {1}) - {2}::UBIGINT AS sum_from_l0
       )',
      dggrs, max_level, shared_boundary
   ), ' UNION ALL ')
   FROM t
);
FROM query(getvariable('q3'));
SELECT 'PASS: all 9 pentagonal shared-boundary checks matched' AS summary;
