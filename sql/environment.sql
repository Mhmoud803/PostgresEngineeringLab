-- Server version
SELECT version();

-- Verify major version
SELECT
    current_setting('server_version') AS server_version,
    current_setting('server_version_num')::int / 10000
        AS major_version,
    current_setting('server_version_num')::int / 10000 = 18
        AS version_matches;

-- Performance-related settings
SELECT
    name,
    current_setting(name) AS value,
    source,
    short_desc
FROM pg_settings
WHERE name IN (
    'shared_buffers',
    'work_mem',
    'effective_cache_size',
    'maintenance_work_mem',
    'max_connections',
    'TimeZone',
    'max_worker_processes',
    'max_parallel_workers',
    'max_parallel_workers_per_gather',
    'parallel_setup_cost',
    'parallel_tuple_cost',
    'min_parallel_table_scan_size',
    'min_parallel_index_scan_size',
    'random_page_cost',
    'seq_page_cost'
)
ORDER BY name;
