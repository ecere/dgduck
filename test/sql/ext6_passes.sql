.bail on
.timer on
LOAD 'build/release/dggal_store.duckdb_extension';

-- ============================================================================
-- 4. 3-pass fresh-store COG raster import + overviews (Ext 6 leak check)
-- ============================================================================
INSTALL spatial;
LOAD spatial;

.shell rm -rf /tmp/dggal_cog_lk && mkdir -p /tmp/dggal_cog_lk
SELECT dggal_store_init('cog_lk1', '/tmp/dggal_cog_lk', 'cog_lk1', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), 14, 5, 'COG Leak 1', '');
-- Run the same dggal_store_import('cog_lk1', ...) + dggal_store_rebuild_overviews('cog_lk1') from Ext 6
--INSERT INTO rss_log SELECT 'cog_pass_1', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_cog_lk && mkdir -p /tmp/dggal_cog_lk
SELECT dggal_store_init('cog_lk2', '/tmp/dggal_cog_lk', 'cog_lk2', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), 14, 5, 'COG Leak 2', '');
-- Run the same dggal_store_import('cog_lk2', ...) + dggal_store_rebuild_overviews('cog_lk2') from Ext 6
--INSERT INTO rss_log SELECT 'cog_pass_2', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_cog_lk && mkdir -p /tmp/dggal_cog_lk
SELECT dggal_store_init('cog_lk3', '/tmp/dggal_cog_lk', 'cog_lk3', 'IVEA9R', dggal_get_64k_depth('IVEA9R'), 14, 5, 'COG Leak 3', '');
-- Run the same dggal_store_import('cog_lk3', ...) + dggal_store_rebuild_overviews('cog_lk3') from Ext 6
--INSERT INTO rss_log SELECT 'cog_pass_3', ROUND(regexp_extract(content, 'VmRSS:\s+(\d+)', 1)::BIGINT / 1024.0, 1) FROM read_text('/proc/self/status');

.shell rm -rf /tmp/dggal_cog_lk
