# DGGAL Extension for DuckDB

An extension for DuckDB, based on **C Extension API** template, for [DGGAL](https://dggal.org).

This repository is currently organized as two extensions:

- `dggal`: only the grid functionality
- `dggal_store`: the grid functionality, plus the SQLite/DGGS-UBJSON data store

## Usage Examples

### Core `dggal`

```sql
LOAD dggal;

-- Convert coordinates <-> zone IDs, inspect 64-bit ID & native 5x6 CRS centroid, and generate WKT geometry
SELECT
   dggal_get_zone_from_wgs84_point('ISEA3H', 9, 45.4215, -75.6972) AS zone_id,
   format('{:#x}', zone_id) AS zone_id_hex,
   dggal_get_zone_text_id('ISEA3H', zone_id) AS zid_text,
   dggal_get_zone_crs_centroid('ISEA3H', zone_id, 0) AS crs_centroid,
   dggal_get_zone_area('ISEA3H', zone_id) / 1e6 AS area_km2,
   dggal_get_zone_wgs84_wkt('ISEA3H', zone_id) AS wkt,
   dggal_get_zone_wgs84_refined_wkt('ISEA3H', zone_id) AS refined_wkt;

-- List and compact zones intersecting a bounding box as a streamable table (or scalar UBIGINT[] array)
SELECT zone_id, zid_text, level, edge_count, lat, lon
FROM dggal_zones('ISEA3H', level := 10, bbox := [44.0, -76.0, 46.0, -74.0], compact := true)
LIMIT 5;

SELECT len(dggal_list_zones('ISEA3H', 10, [44.0, -76.0, 46.0, -74.0])) AS zone_count;

-- Enumerate sub-zones with deterministic sub_idx, WGS84 & 5x6 CRS coordinates, parents, children, and neighbors
SELECT
   sub_idx, zid_text, lat, lon, x, y,
   dggal_get_zone_text_id('ISEA3H', dggal_get_zone_primary_parent('ISEA3H', zone_id)) AS primary_parent,
   list_transform(
      dggal_get_zone_parents('ISEA3H', zone_id),
      lambda p: dggal_get_zone_text_id('ISEA3H', p)
   ) AS parents,
   list_transform(
      dggal_get_zone_children('ISEA3H', zone_id),
      lambda c: dggal_get_zone_text_id('ISEA3H', c)
   ) AS children,
   list_transform(
      dggal_get_zone_neighbors('ISEA3H', zone_id),
      lambda n: dggal_get_zone_text_id('ISEA3H', n)
   ) AS neighbors
FROM dggal_sub_zones('ISEA3H', 'A4-0-A', 2)
LIMIT 5;

-- Match refinement level across different DGGRSs by equal reference zone area
SELECT
   dggal_get_64k_depth('IVEA9R') AS depth,
   dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)) AS matching_level;

-- Pair sub-zones of a root zone as a patch within a training/inference batch,
-- attaching continuous azimuthal equidistant embeddings (local_x, local_y, local_r2)
-- so attention and set-based models can reason over 2D spatial layout rather than 1D index order
SELECT sz.sub_idx, sz.zid_text, sz.lat, sz.lon, tpl.local_x, tpl.local_y, tpl.local_r2
FROM dggal_sub_zones('IVEA3H', 'A4-0-A', 4) sz
JOIN dggal_patch_template('IVEA3H', 'A4-0-A', 4) tpl ON sz.sub_idx = tpl.sub_idx
LIMIT 5;
```

### `dggal_store` Ingestion Patterns

> IMPORTANT: Wrap `dggal_store_import(...)` in `SUM(...)` (or `SET preserve_insertion_order = false`) so DuckDB runs root-zone imports in parallel across worker threads.

#### Quickstart: Initialize, Ingest, Rebuild Overviews & Query

```sql
LOAD dggal_store;

-- Initialize a multi-resolution IVEA3H store (depth 10, max level 14)
SELECT dggal_store_init('demo', 'data', 'elev', 'IVEA3H', 10, 14, 5, 'Elevation', 'Demo DGGS-UBJSON store');

-- Parallel vectorized root-zone ingestion using dggal_store_import()
SELECT SUM(cells_written) FROM dggal_store_import(
   'demo',
   'SELECT list_transform(
       list_zip($lons, $lats),
       lambda p: 450.0 + 100.0 * sin(radians(p[2])) * cos(radians(p[1]))
    ) AS Elevation',
   bbox := [45.0, -76.5, 46.0, -75.0]
);

-- Build multi-resolution overviews (levels 13 -> 0), inspect metadata, and read values back
SELECT dggal_store_rebuild_overviews('demo');
SELECT dggal_store_info('demo');
SELECT * FROM dggal_store_list_roots('demo', level := 14) LIMIT 5;
SELECT zid_text, lat, lon, Elevation FROM dggal_store_read('demo', level := 12, bbox := [45.0, -76.5, 46.0, -75.0]) LIMIT 5;
```

#### 1. Store-to-Store (Same DGGRS)

```sql
SELECT dggal_store_init('dst', 'data', 'out', 'IVEA3H', 10, 14, 5, 'Copy', 'Same-DGGRS import');

-- Packet passthrough (fastest: copies LIST<DOUBLE> packets directly)
SELECT SUM(cells_written) FROM dggal_store_import(
   'dst',
   'SELECT Elevation FROM dggal_store_read(''demo'', level := 14, root_zone := $rz, packets := true)',
   bbox := [45.0, -76.5, 46.0, -75.0]
);

-- Positional sub_idx (scalar rows ordered by 0-based sub_idx within $rz)
SELECT SUM(cells_written) FROM dggal_store_import(
   'dst',
   'SELECT sub_idx, Elevation FROM dggal_store_read(''demo'', level := 14, root_zone := $rz)',
   bbox := [45.0, -76.5, 46.0, -75.0]
);

-- Canonical zone_id lookup (scalar rows keyed by zone_id)
SELECT SUM(cells_written) FROM dggal_store_import(
   'dst',
   'SELECT zone_id, Elevation FROM dggal_store_read(''demo'', level := 14, root_zone := $rz)',
   bbox := [45.0, -76.5, 46.0, -75.0]
);
```

#### 2. Cross-DGGRS Resampling (Same Projection vs. Different Projection)

```sql
-- Same-projection resampling (e.g. IVEA3H -> IVEA9R): join directly in native CRS (x, y) without WGS84 round-trips
SELECT dggal_store_init(
   'ivea9r', 'data', 'imp_ivea9r', 'IVEA9R',
   dggal_get_64k_depth('IVEA9R'),
   dggal_get_level_from_ref_zone_area('IVEA9R', dggal_get_ref_zone_area('IVEA3H', 13)),
   4, 'IVEA9R', 'Same-projection cross-DGGRS'
);

SELECT SUM(cells_written) FROM dggal_store_import(
   'ivea9r',
   'SELECT sz.sub_idx, g.Elevation
    FROM dggal_sub_zones(''IVEA9R'', $rz, $depth) sz
    JOIN dggal_store_read(''demo'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_crs_point(''IVEA3H'', 13, 0, sz.x, sz.y)',
   bbox := [45.0, -76.5, 46.0, -75.0]
);

-- Cross-projection resampling (e.g. IVEA3H -> HEALPix_NUNIQ): join via WGS84 (lat, lon)
SELECT dggal_store_init(
   'healpix', 'data', 'imp_healpix', 'HEALPix_NUNIQ',
   dggal_get_64k_depth('HEALPix_NUNIQ'),
   dggal_get_level_from_ref_zone_area('HEALPix_NUNIQ', dggal_get_ref_zone_area('IVEA3H', 13)),
   4, 'HEALPix', 'Cross-projection cross-DGGRS'
);

SELECT SUM(cells_written) FROM dggal_store_import(
   'healpix',
   'SELECT sz.sub_idx, g.Elevation
    FROM dggal_sub_zones(''HEALPix_NUNIQ'', $rz, $depth) sz
    JOIN dggal_store_read(''demo'', level := 13, bbox := [$ymin, $xmin, $ymax, $xmax]) g
      ON g.zone_id = dggal_get_zone_from_wgs84_point(''IVEA3H'', 13, sz.lat, sz.lon)',
   bbox := [45.0, -76.5, 46.0, -75.0]
);
```

#### 3. Raster Resampling (Cloud-Optimized GeoTIFF via `$lons` / `$lats`)

Prepare `dem-cog.tiff` from `data/elev` using `dgg-export` (`dgg-vibes`) and GDAL:

```bash
dgg-export data dem.tif --collection elev --level 14
gdal_translate dem.tif dem-cog.tiff -of COG
```

Then sample full root-zone coordinate arrays (`$lons`, `$lats`) in one vectorized call using DuckDB's `raster` community extension:

```sql
INSTALL raster FROM community;
LOAD raster;

SELECT dggal_store_init('cog', 'data', 'imp_cog', 'IVEA3H', 10, 14, 5, 'COG', 'Vectorized raster sampling');

-- Sample full root-zone coordinate arrays ($lons, $lats) in one vectorized call; NULL cells omit empty packets
SELECT SUM(cells_written) FROM dggal_store_import(
   'cog',
   'SELECT list_transform(
       RT_CoordValues(''dem-cog.tiff'', 0, $lons, $lats, -99999.0),
       lambda v: CASE WHEN v > 0 THEN v ELSE NULL END
    ) AS Elevation',
   bbox := [45.0, -76.5, 46.0, -75.0]
);
```

#### 4. Vector / Point Aggregation (Parquet / Spatial Bounded by `$xmin`, `$ymin`, `$xmax`, `$ymax`)

```sql
-- Generate sample points Parquet file
COPY (
   SELECT 45.0 + (i % 100) * 0.01 AS lat, -76.5 + (i // 100) * 0.015 AS lon
   FROM range(10000) t(i)
) TO 'points.parquet' (FORMAT PARQUET);

SELECT dggal_store_init('pts', 'data', 'imp_pts', 'IVEA3H', 10, 14, 5, 'Density', 'Bounded point aggregation');

-- Slice input Parquet by root bbox ($xmin..$ymax), index points into zones, and compute density
SELECT SUM(cells_written) FROM dggal_store_import(
   'pts',
   'SELECT
       dggal_get_zone_from_wgs84_point(''IVEA3H'', 14, lat, lon) AS zone_id,
       count(*)::DOUBLE / (dggal_get_zone_area(''IVEA3H'', zone_id) / 1e6) AS density_km2
    FROM ''points.parquet''
    WHERE lon BETWEEN $xmin AND $xmax AND lat BETWEEN $ymin AND $ymax
    GROUP BY zone_id',
   bbox := [45.0, -76.5, 46.0, -75.0]
);

-- Build multi-resolution overviews (levels 13 -> 0) and query back
SELECT dggal_store_rebuild_overviews('pts');

SELECT zid_text, lat, lon, density_km2 FROM dggal_store_read('pts', level := 12, bbox := [45.0, -76.5, 46.0, -75.0])
WHERE density_km2 IS NOT NULL
LIMIT 10;
```

### Spatial ML Training & Inference (Scale- & Location-Agnostic Patches)

Quantize global geospatial data into a `dggal_store` and pair each root zone's `packets := true` token array with `dggal_patch_template` to feed unordered token sets and continuous local azimuthal equidistant coordinates `(local_x, local_y, local_r2)` directly into spatial transformers or GNNs—without latitude distortion, location leakage, or ragged raster padding:

```sql
-- Stream training/inference batches: one row = one root-zone patch of N unordered token structs
-- {elev, x, y, r2} aligned by sub_idx (local_x, local_y in [-1, 1], local_r2 = local_x² + local_y²)
WITH tpl AS (
   SELECT
      list(local_x ORDER BY sub_idx) AS lx,
      list(local_y ORDER BY sub_idx) AS ly,
      list(local_r2 ORDER BY sub_idx) AS lr2
   FROM dggal_patch_template('IVEA3H', 'A4-0-A', 10)
)
SELECT
   p.root_zone,
   p.rz_text,
   list_transform(
      list_zip(p.Elevation, tpl.lx, tpl.ly, tpl.lr2),
      lambda t: {elev: t[1], x: t[2], y: t[3], r2: t[4]}
   ) AS tokens
FROM dggal_store_read('demo', level := 14, packets := true) p
CROSS JOIN tpl
LIMIT 32;
```

Because `dggal_patch_template` normalizes sub-zone offsets in a local azimuthal equidistant projection centered on the root zone, the same template applies
uniformly across any region of the globe and—when paired with multi-resolution overviews—across any refinement level.

## Function Reference

All functions take a `dggrs` name string first, except `dggal_crs` and the `dggal_store_*` functions.

Zone identifiers are 64-bit unsigned integers (`UBIGINT`). Parameters typed `ANY` accept either a `UBIGINT` zone ID or a `VARCHAR` textual zone ID.

### Supported DGGRSs

Pass any of these 19 exact identifiers as the `dggrs` argument:

| `dggrs` Identifier                                | Aperture | Cell Geometry & Indexing                                    |
| :------------------------------------------------ | :------: | :---------------------------------------------------------- |
| **GNOSIS Global Grid**                            |          |                                                             |
| `GNOSISGlobalGrid`                                |    4     | Equirectangular-aligned quadrilaterals (adaptive longitude) |
| **ISEA** (Icosahedral Snyder Equal Area)          |          |                                                             |
| `ISEA4R`                                          |    4     | Rhombuses                                                   |
| `ISEA9R`                                          |    9     | Rhombuses                                                   |
| `ISEA3H`                                          |    3     | Hexagons (12 pentagons per level)                           |
| `ISEA7H`                                          |    7     | Hexagons (12 pentagons per level)                           |
| `ISEA7H_Z7` (IGEO7)                               |    7     | Hexagons (12 pentagons per level, Z7 indexing)              |
| **IVEA** (Icosahedral Vertex-oriented Equal Area) |          |                                                             |
| `IVEA4R`                                          |    4     | Rhombuses                                                   |
| `IVEA9R`                                          |    9     | Rhombuses                                                   |
| `IVEA3H`                                          |    3     | Hexagons (12 pentagons per level)                           |
| `IVEA7H`                                          |    7     | Hexagons (12 pentagons per level)                           |
| `IVEA7H_Z7`                                       |    7     | Hexagons (12 pentagons per level, Z7 indexing)              |
| **RTEA** (Rhombic Triacontahedral Equal Area)     |          |                                                             |
| `RTEA4R`                                          |    4     | Rhombuses                                                   |
| `RTEA9R`                                          |    9     | Rhombuses                                                   |
| `RTEA3H`                                          |    3     | Hexagons (12 pentagons per level)                           |
| `RTEA7H`                                          |    7     | Hexagons (12 pentagons per level)                           |
| `RTEA7H_Z7`                                       |    7     | Hexagons (12 pentagons per level, Z7 indexing)              |
| **HEALPix / rHEALPix**                            |          |                                                             |
| `HEALPix`                                         |    4     | Quadrilaterals ($H=4, K=3$)                                 |
| `HEALPix_NUNIQ`                                   |    4     | Quadrilaterals ($H=4, K=3$, NUNIQ zone IDs)                 |
| `rHEALPix`                                        |    9     | Quadrilaterals in projected space (50° E)                   |

### Structural & Definition Functions

| Properties of the DGGRS as a Whole |
| :--- |
| **`dggal_get_refinement_ratio`** |
|    Grid aperture (refinement factor between consecutive levels) of the DGGRS. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_max_dggrs_zone_level`** |
|    Highest refinement level representable by a 64-bit zone ID in this DGGRS. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_max_depth`** |
|    Deepest relative depth permitted when materializing a full list of sub-zones. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_index_max_depth`** |
|    Deepest relative depth at which sub-zone order indices can be queried and resolved. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_64k_depth`** |
|    Relative depth at which a typical parent zone contains roughly 64,000 sub-zones. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_max_children`** |
|    Upper limit on immediate child zones per zone in this DGGRS. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_max_parents`** |
|    Upper limit on immediate parent zones per zone in this DGGRS. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_get_max_neighbors`** |
|    Upper limit on neighboring zones per zone in this DGGRS. |
|    `(dggrs VARCHAR) → INTEGER` |
| **`dggal_count_zones`** |
|    Global count of zones at `level`. |
|    `(dggrs VARCHAR, level INTEGER) → UBIGINT` |

| Properties of a Specific Zone |
| :--- |
| **`dggal_get_zone_level`** |
|    Refinement level of `zone`. |
|    `(dggrs VARCHAR, zone UBIGINT) → INTEGER` |
| **`dggal_get_zone_area`** |
|    Geodetic surface area of `zone` in square meters. |
|    `(dggrs VARCHAR, zone UBIGINT) → DOUBLE` |
| **`dggal_count_zone_edges`** |
|    Number of boundary edges of `zone`. |
|    `(dggrs VARCHAR, zone UBIGINT) → INTEGER` |
| **`dggal_count_sub_zones`** |
|    Total sub-zones inside `zone` at relative `depth`. |
|    `(dggrs VARCHAR, zone UBIGINT, depth INTEGER) → UBIGINT` |

| Scale / Resolution / Reference Area → Refinement Level |
| :--- |
| **`dggal_get_level_from_meters_per_sub_zone`** |
|    Parent zone refinement level matching a target physical spacing (`meters_per_sub_zone`) at `relative_depth`. |
|    `(dggrs VARCHAR, meters_per_sub_zone DOUBLE, relative_depth INTEGER) → INTEGER` |
| **`dggal_get_level_from_ref_zone_area`** |
|    Refinement level whose reference zone area best matches `ref_area` (in square meters). |
|    `(dggrs VARCHAR, ref_area DOUBLE) → INTEGER` |
| **`dggal_get_level_from_scale_denominator`** |
|    Parent zone refinement level matching a map `scale_denominator` for `relative_depth` and display pitch `mm_per_pixel`. |
|    `(dggrs VARCHAR, scale_denominator DOUBLE, relative_depth INTEGER, mm_per_pixel DOUBLE) → INTEGER` |
| **`dggal_get_level_from_pixels_and_extent`** |
|    Parent zone refinement level matching viewport pixel dimensions (`width`, `height`), WGS84 bounding box (in degrees), and `relative_depth`. |
|    `(dggrs VARCHAR, min_lat DOUBLE, min_lon DOUBLE, max_lat DOUBLE, max_lon DOUBLE, width INTEGER, height INTEGER, relative_depth INTEGER) → INTEGER` |

| Refinement Level → Scale / Resolution / Reference Area |
| :--- |
| **`dggal_get_meters_per_sub_zone_from_level`** |
|    Physical meters per sub-zone for a parent zone at `level` and `relative_depth`. |
|    `(dggrs VARCHAR, level INTEGER, relative_depth INTEGER) → DOUBLE` |
| **`dggal_get_ref_zone_area`** |
|    Reference zone area in square meters at `level`. |
|    `(dggrs VARCHAR, level INTEGER) → DOUBLE` |
| **`dggal_get_scale_denominator_from_level`** |
|    Cartographic scale denominator for a parent zone at `level`, `relative_depth`, and display pitch `mm_per_pixel`. |
|    `(dggrs VARCHAR, level INTEGER, relative_depth INTEGER, mm_per_pixel DOUBLE) → DOUBLE` |

### Zone Relationship & Topology

| Immediate Topological Relationships |
| :--- |
| **`dggal_get_zone_parents`** |
|    Immediate parent zones of `zone` at `level - 1`. |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT[]` |
| **`dggal_get_zone_children`** |
|    Immediate child zones of `zone` at `level + 1`. |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT[]` |
| **`dggal_get_zone_neighbors`** |
|    Neighboring zones adjacent to `zone` at the same refinement level. |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT[]` |
| **`dggal_get_zone_neighbor_types`** |
|    Neighbor direction/adjacency type codes corresponding to `dggal_get_zone_neighbors`. |
|    `(dggrs VARCHAR, zone UBIGINT) → INTEGER[]` |
| **`dggal_get_zone_primary_parent`** |
|    Primary parent zone of `zone` (or `NULL` at level 0). |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT` |

| Special Topological Relationships |
| :--- |
| **`dggal_get_zone_centroid_parent`** |
|    Parent zone of `zone` that is itself a centroid child (where supported). |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT` |
| **`dggal_get_zone_centroid_child`** |
|    Centroid child zone of `zone` at `level + 1` (where supported). |
|    `(dggrs VARCHAR, zone UBIGINT) → UBIGINT` |
| **`dggal_is_zone_centroid_child`** |
|    Check whether `zone` is the centroid child of a parent zone. |
|    `(dggrs VARCHAR, zone UBIGINT) → BOOLEAN` |

| Topological Queries |
| :--- |
| **`dggal_are_zones_neighbors`** |
|    Check whether zones `a` and `b` are neighbors. |
|    `(dggrs VARCHAR, a UBIGINT, b UBIGINT) → BOOLEAN` |
| **`dggal_are_zones_siblings`** |
|    Check whether zones `a` and `b` are siblings sharing a parent. |
|    `(dggrs VARCHAR, a UBIGINT, b UBIGINT) → BOOLEAN` |
| **`dggal_do_zones_overlap`** |
|    Check whether zones `a` and `b` overlap spatially. |
|    `(dggrs VARCHAR, a UBIGINT, b UBIGINT) → BOOLEAN` |
| **`dggal_does_zone_contain`** |
|    Check whether `haystack` contains `needle`. |
|    `(dggrs VARCHAR, haystack UBIGINT, needle UBIGINT) → BOOLEAN` |
| **`dggal_is_zone_contained_in`** |
|    Check whether `needle` is contained within `haystack`. |
|    `(dggrs VARCHAR, needle UBIGINT, haystack UBIGINT) → BOOLEAN` |
| **`dggal_is_zone_ancestor_of`** |
|    Check whether `ancestor` is an ancestor of `descendant` within `max_depth`. |
|    `(dggrs VARCHAR, ancestor UBIGINT, descendant UBIGINT, max_depth INTEGER) → BOOLEAN` |
| **`dggal_is_zone_descendant_of`** |
|    Check whether `descendant` is a descendant of `ancestor` within `max_depth`. |
|    `(dggrs VARCHAR, descendant UBIGINT, ancestor UBIGINT, max_depth INTEGER) → BOOLEAN` |
| **`dggal_is_zone_immediate_parent_of`** |
|    Check whether `parent` is an immediate parent of `child`. |
|    `(dggrs VARCHAR, parent UBIGINT, child UBIGINT) → BOOLEAN` |
| **`dggal_is_zone_immediate_child_of`** |
|    Check whether `child` is an immediate child of `parent`. |
|    `(dggrs VARCHAR, child UBIGINT, parent UBIGINT) → BOOLEAN` |
| **`dggal_zone_has_sub_zone`** |
|    Check whether `haystack` has `needle` as a sub-zone. |
|    `(dggrs VARCHAR, haystack UBIGINT, needle UBIGINT) → BOOLEAN` |

| Zone Compaction |
| :--- |
| **`dggal_compact_zones`** |
|    Compact a list of zones by recursively replacing a complete set of children of a parent zone with that parent zone. |
|    `(dggrs VARCHAR, zones UBIGINT[]) → UBIGINT[]` |

| Sub-Zone Listing & Deterministic Order Index Conversion |
| :--- |
| **`dggal_get_sub_zones`** |
|    Sub-zones of `zone` at relative `depth` in deterministic order. |
|    `(dggrs VARCHAR, zone UBIGINT, depth INTEGER) → UBIGINT[]` |
| **`dggal_sub_zones`** |
|    Table function streaming sub-zones of `zone` at relative `depth` in deterministic order with text IDs, indices, and coordinates. |
|    `(dggrs VARCHAR, zone ANY, depth INTEGER) → TABLE(zone_id UBIGINT, zid_text VARCHAR, root_zone UBIGINT, rz_text VARCHAR, depth INTEGER, edge_count INTEGER, sub_idx INTEGER, lat DOUBLE, lon DOUBLE, x DOUBLE, y DOUBLE)` |
| **`dggal_patch_template`** |
|    Table function returning normalized local azimuthal equidistant coordinates (`local_x`, `local_y` in `[-1, 1]`) and squared radial distance from the patch center (`local_r2 = local_x² + local_y²`) for sub-zones of `zone` at `depth`, providing scale- and location-agnostic spatial embeddings for unordered token sets. |
|    `(dggrs VARCHAR, zone ANY, depth INTEGER) → TABLE(edge_count INTEGER, sub_idx INTEGER, local_x DOUBLE, local_y DOUBLE, local_r2 DOUBLE)` |
| **`dggal_get_first_sub_zone`** |
|    First sub-zone of `parent` at `relative_depth` according to the deterministic order of sub-zones. |
|    `(dggrs VARCHAR, parent UBIGINT, relative_depth INTEGER) → UBIGINT` |
| **`dggal_get_sub_zone_at_index`** |
|    Sub-zone at zero-based `index` and `relative_depth` for `parent` in deterministic order. |
|    `(dggrs VARCHAR, parent UBIGINT, relative_depth INTEGER, index BIGINT) → UBIGINT` |
| **`dggal_get_sub_zone_index`** |
|    Zero-based index of `sub_zone` within `parent`'s sub-zones in deterministic order (`-1` if not found). |
|    `(dggrs VARCHAR, parent UBIGINT, sub_zone UBIGINT) → BIGINT` |

| Sub-Zone Centroids |
| :--- |
| **`dggal_get_sub_zone_wgs84_centroids`** |
|    Centroids in WGS84 geodetic coordinates (`lat`, `lon` in degrees) for all sub-zones of `zone` at `relative_depth` in deterministic order. |
|    `(dggrs VARCHAR, zone ANY, relative_depth INTEGER) → STRUCT(lat DOUBLE, lon DOUBLE)[]` |
| **`dggal_get_sub_zone_crs_centroids`** |
|    Centroids in the DGGRS native CRS (`x`, `y`) for all sub-zones of `zone` at `relative_depth` in deterministic order. |
|    `(dggrs VARCHAR, zone ANY, relative_depth INTEGER) → STRUCT(x DOUBLE, y DOUBLE)[]` |

### Zone Geometry & CRS

| CRS Construction |
| :--- |
| **`dggal_crs`** |
|    Construct a packed 64-bit `CRS` identifier from authority `registry`, `code`, and optional elevation flag `h`. |
|    `(registry INTEGER, code UINTEGER, h INTEGER) → UBIGINT` |

| Centroids & Extents |
| :--- |
| **`dggal_get_zone_wgs84_centroid`** |
|    Centroid of `zone` in WGS84 geodetic coordinates (`lat`, `lon` in degrees). |
|    `(dggrs VARCHAR, zone UBIGINT) → STRUCT(lat DOUBLE, lon DOUBLE)` |
| **`dggal_get_zone_crs_centroid`** |
|    Centroid of `zone` in `crs` (`0` uses the DGGRS native CRS). |
|    `(dggrs VARCHAR, zone UBIGINT, crs UBIGINT) → STRUCT(x DOUBLE, y DOUBLE)` |
| **`dggal_get_zone_wgs84_extent`** |
|    Bounding extent of `zone` in WGS84 geodetic coordinates (`min_lat`, `min_lon`, `max_lat`, `max_lon` in degrees). |
|    `(dggrs VARCHAR, zone UBIGINT) → STRUCT(min_lat DOUBLE, min_lon DOUBLE, max_lat DOUBLE, max_lon DOUBLE)` |
| **`dggal_get_zone_crs_extent`** |
|    Bounding extent of `zone` in `crs` (`0` uses the DGGRS native CRS). |
|    `(dggrs VARCHAR, zone UBIGINT, crs UBIGINT) → STRUCT(min_x DOUBLE, min_y DOUBLE, max_x DOUBLE, max_y DOUBLE)` |


| Base & Refined Vertices and WKT |
| :--- |
| **`dggal_get_zone_wgs84_vertices`** |
|    Primary boundary vertices of `zone` in WGS84 geodetic coordinates (`lat`, `lon` in degrees). |
|    `(dggrs VARCHAR, zone UBIGINT) → STRUCT(lat DOUBLE, lon DOUBLE)[]` |
| **`dggal_get_zone_wgs84_refined_vertices`** |
|    Boundary vertices of `zone` in WGS84 geodetic coordinates (in degrees), refined with intermediate edge points (`edge_refinement` is optional and defaults to `0` for automatic refinement; behavior for non-zero values is undefined, so omit or pass `0`). |
|    `(dggrs VARCHAR, zone UBIGINT[, edge_refinement INTEGER]) → STRUCT(lat DOUBLE, lon DOUBLE)[]` |
| **`dggal_get_zone_crs_vertices`** |
|    Primary boundary vertices of `zone` in `crs` (`0` uses the DGGRS native CRS). |
|    `(dggrs VARCHAR, zone UBIGINT, crs UBIGINT) → STRUCT(x DOUBLE, y DOUBLE)[]` |
| **`dggal_get_zone_refined_crs_vertices`** |
|    Boundary vertices of `zone` in `crs` (`0` uses the DGGRS native CRS), refined with intermediate edge points (`edge_refinement` is optional and defaults to `0` for automatic refinement; behavior for non-zero values is undefined, so omit or pass `0`). |
|    `(dggrs VARCHAR, zone UBIGINT, crs UBIGINT[, edge_refinement INTEGER]) → STRUCT(x DOUBLE, y DOUBLE)[]` |
| **`dggal_get_zone_wgs84_wkt`** |
|    WGS84 `POLYGON` Well-Known Text (WKT) geometry of `zone` (`lon lat` axis order) from its primary boundary vertices, with centroid-centered longitude wrapping and counter-clockwise exterior ring winding. |
|    `(dggrs VARCHAR, zone UBIGINT) → VARCHAR` |
| **`dggal_get_zone_wgs84_refined_wkt`** |
|    WGS84 `POLYGON` Well-Known Text (WKT) geometry of `zone` (`lon lat` axis order) from its refined boundary vertices (`edge_refinement` is optional and defaults to `0` for automatic refinement; behavior for non-zero values is undefined, so omit or pass `0`). |
|    `(dggrs VARCHAR, zone UBIGINT[, edge_refinement INTEGER]) → VARCHAR` |
| **`dggal_get_zone_wgs84_wkb`** |
|    WGS84 `POLYGON` Well-Known Binary (WKB) geometry of `zone` (`lon lat` axis order, little-endian) from its primary boundary vertices, with centroid-centered longitude wrapping and counter-clockwise exterior ring winding. |
|    `(dggrs VARCHAR, zone UBIGINT) → BLOB` |
| **`dggal_get_zone_wgs84_refined_wkb`** |
|    WGS84 `POLYGON` Well-Known Binary (WKB) geometry of `zone` (`lon lat` axis order, little-endian) from its refined boundary vertices (`edge_refinement` is optional and defaults to `0` for automatic refinement; behavior for non-zero values is undefined, so omit or pass `0`). |
|    `(dggrs VARCHAR, zone UBIGINT[, edge_refinement INTEGER]) → BLOB` |

### Zone Lookup & Extent Listing

| Text / 64-bit Integer Zone Identifier Conversion |
| :--- |
| **`dggal_get_zone_from_text_id`** |
|    Decode a textual zone identifier (e.g., `'A4-0-A'`) into its 64-bit `UBIGINT` zone ID. |
|    `(dggrs VARCHAR, zone_id VARCHAR) → UBIGINT` |
| **`dggal_get_zone_text_id`** |
|    Encode a 64-bit `UBIGINT` zone ID into its textual identifier. |
|    `(dggrs VARCHAR, zone UBIGINT) → VARCHAR` |

| Zone from Point |
| :--- |
| **`dggal_get_zone_from_wgs84_point`** |
|    Zone at `level` containing the WGS84 coordinates `(lat, lon)` in degrees. |
|    `(dggrs VARCHAR, level INTEGER, lat DOUBLE, lon DOUBLE) → UBIGINT` |
| **`dggal_get_zone_from_crs_point`** |
|    Zone at `level` containing the coordinates `(x, y)` in `crs` (`0` uses the DGGRS native CRS). |
|    `(dggrs VARCHAR, level INTEGER, crs UBIGINT, x DOUBLE, y DOUBLE) → UBIGINT` |

| Listing Zones |
| :--- |
| **`dggal_zones`** |
|    Table function streaming zones of `dggrs` at `level` (default `0`), optionally filtered by WGS84 `bbox := [min_lat, min_lon, max_lat, max_lon]` in degrees and compacted with `compact := true`. |
|    `(dggrs VARCHAR[, level INTEGER, bbox DOUBLE[], compact BOOLEAN]) → TABLE(zone_id UBIGINT, zid_text VARCHAR, level INTEGER, edge_count INTEGER, lat DOUBLE, lon DOUBLE, x DOUBLE, y DOUBLE)` |
| **`dggal_list_zones`** |
|    All global zones at `level`, or zones intersecting the optional WGS84 bounding box `[min_lat, min_lon, max_lat, max_lon]` in degrees. |
|    `(dggrs VARCHAR, level INTEGER[, bbox DOUBLE[]]) → UBIGINT[]` |

### SQLite / DGGS-UBJSON Data Store (`dggal_store` Extension)

The `dggal_store` extension exposes all `dggal` functions above plus functions to initialize, read from and write/import into SQLite / DGGS-UBJSON datastores (identified by a registered `alias`):

| SQLite / DGGS-UBJSON Data Store |
| :--- |
| **`dggal_store_read`** |
|    Table function querying `alias` at `level` (with optional `root_zone`, `fields`, `bbox`, and `packets` named arguments). |
|    `(alias VARCHAR, level INTEGER, root_zone UBIGINT, fields VARCHAR[], bbox DOUBLE[], packets BOOLEAN) → TABLE(...)` |
|    When `packets := false` (default), returns `TABLE(zone_id UBIGINT, zid_text VARCHAR, root_zone UBIGINT, rz_text VARCHAR, depth INTEGER, edge_count INTEGER, sub_idx INTEGER, lat DOUBLE, lon DOUBLE, x DOUBLE, y DOUBLE, <field> DOUBLE, ...)`. |
|    When `packets := true`, returns `TABLE(root_zone UBIGINT, rz_text VARCHAR, depth INTEGER, edge_count INTEGER, <field> DOUBLE[], ...)`. |
| **`dggal_store_list_roots`** |
|    Table function enumerating root zones in `alias` (with optional `level`, `bbox`, and `existing` filters). |
|    `(alias VARCHAR, level INTEGER, bbox DOUBLE[], existing BOOLEAN) → TABLE(package VARCHAR, base_zone UBIGINT, root_zone UBIGINT)` |
| **`dggal_store_init`** |
|    Initialize and register a DGGS datastore under `alias` backed by `data_root` and `collection`. |
|    `(alias VARCHAR, data_root VARCHAR, collection VARCHAR, dggrs VARCHAR, depth INTEGER, max_refinement_level INTEGER, group_size INTEGER, title VARCHAR, description VARCHAR) → BOOLEAN` |
| **`dggal_store_info`** |
|    Return metadata, grid parameters, and field names for the datastore registered as `alias`. |
|    `(alias VARCHAR) → STRUCT(dggrs VARCHAR, depth INTEGER, max_level INTEGER, is_vector BOOLEAN, fields VARCHAR[])` |
| **`dggal_store_write`** |
|    Write a sub-zone value packet for `root_zone` and `field_name` into `alias`. |
|    `(alias VARCHAR, root_zone UBIGINT, field_name VARCHAR, values DOUBLE[]) → BOOLEAN` |
| **`dggal_store_import`** |
|    Table function importing external data from `source` into `alias` (with optional `bbox`, `fields`, and `zone_col` named arguments). |
|    `(alias VARCHAR, source VARCHAR, bbox DOUBLE[], fields VARCHAR[], zone_col VARCHAR) → TABLE(packages_written BIGINT, packets_written BIGINT, cells_written BIGINT)` |
| **`dggal_store_rebuild_overviews`** |
|    Recompute coarser-level overview pyramids across `alias`. |
|    `(alias VARCHAR) → BOOLEAN` |

## Building

Dependencies:

- The [eC](https://ec-lang.org) compiler and runtime library: https://github.com/ecere/eC (and C bindings)

- The [Discrete Global Grid Abstraction Library](https://dggal.org): https://github.com/ecere/dggal (and C bindings)

Additional dependencies for `dggal_store`:

- The [DGGS-UBJSON](https://docs.ogc.org/is/21-038r1/21-038r1.html#rc_data-ubjson) Data Store module and C bindings: https://github.com/ecere/dggal/tree/main/dggsStore

- The eC SQLite bindings (also embedding SQLite itself): https://github.com/ecere/sqlite

All of these need to be built statically.

The [fetchAndBuild.sh](fetchAndBuild.sh) and [fetchAndBuild.bat](fetchAndBuild.bat) scripts will fetch and build all these,
pass the `DISABLE_MEMMGR=y USE_ATOMICS=y` ECFLAGS to the eC Runtime Library's `Makefile.static` to achieve better performance,
set up the CMake variables `EC_DIR`, `DGGAL_DIR`, and `ECSQLITE_DIR` to point to the correct locations,
and proceed to build the extensions automatically.

You may also want to install [DGGAL High Vibes](https://pypi.org/project/dgg-vibes/) (`pip install dgg-vibes`) for additional tools working with
[DGGS-UBJSON](https://docs.ogc.org/is/21-038r1/21-038r1.html#rc_data-ubjson) Data Stores (import/export/serve/fetch), some newer fixes are available from
https://github.com/ecere/dggal/tree/main/high-vibes

See also the [OGC API - DGGS Demonstration Client](https://github.com/ecere/dggs-client.js) demonstrating use of these extensions.
