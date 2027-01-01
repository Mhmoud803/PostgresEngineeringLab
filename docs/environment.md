# PostgreSQL benchmark environment

The server ran **PostgreSQL 18.7** and passed the major version check for PostgreSQL 18.
The [environment query](../sql/environment.sql) produced the [recorded output](../results/environment.txt) summarized below.

## Host and container resources

| Resource | Docker host | PostgreSQL container |
| --- | --- | --- |
| OS and kernel | Ubuntu 26.04.1 LTS, Linux 6.8.0-146-generic | Debian 13 (trixie), shared host kernel |
| CPU | AMD Ryzen 7 5800H, 8 cores and 16 threads | Quota of 2 CPUs |
| RAM | 13.5 GiB visible to Linux | 2 GiB memory limit |
| Storage | 476.9 GiB NVMe SSD, ext4 | Named volume `postgres_data` mounted at `/var/lib/postgresql` |

The container's `/dev/shm` limit was 256 MiB. The CPU, memory and shared memory
limits reported by `docker inspect` matched [Compose](../compose.yaml).
The planner uses `effective_cache_size` of 4 GB to estimate cache availability.
This setting does not reserve memory or raise the container limit.

## Repeat the checks

From the repository root, create a local `.env` with `POSTGRES_USER`,
`POSTGRES_DB` and `POSTGRES_PASSWORD` for a new lab. For an existing volume,
use the values from its initial setup. Keep this file out of Git.

```sh
docker compose up -d --wait postgres
docker compose config --images
docker compose exec -T postgres grep PRETTY_NAME /etc/os-release
docker compose exec -T postgres sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT 1"'
docker compose exec -T postgres sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < sql/environment.sql
```

The readiness check uses `pg_isready`. The test query returned `1`. Compare
`major_version` with the image tag printed above and check that
`version_matches` is `t`. Update the expected major in the SQL when changing
the image major. The patch version can vary between pulls.

On Linux, check the host and the running container separately. The final
command prints CPU quota in nanocpus and memory limits in bytes.

```sh
grep PRETTY_NAME /etc/os-release
uname -r
lscpu
grep MemTotal /proc/meminfo
df -T "$(docker info --format '{{.DockerRootDir}}')"
lsblk -e7 -o NAME,SIZE,ROTA,TRAN,FSTYPE,MOUNTPOINT
docker inspect --format '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.ShmSize}}' "$(docker compose ps -q postgres)"
```

## Server build

| Field | Recorded value |
| --- | --- |
| Server version | `18.7 (Debian 18.7-1.pgdg13+5)` |
| Major version | `18` |
| Version matches | `t` (true) |
| Platform | `x86_64-pc-linux-gnu`, 64-bit |
| Compiler | `gcc (Debian 14.2.0-19) 14.2.0` |

## Server settings

### Memory, connections and time zone

| Setting | Value | Source | Purpose |
| --- | --- | --- | --- |
| `shared_buffers` | `128MB` | configuration file | Shared memory buffers used by the server |
| `work_mem` | `4MB` | default | Memory limit for individual query operations such as sorts |
| `maintenance_work_mem` | `64MB` | default | Memory limit for maintenance operations |
| `effective_cache_size` | `4GB` | default | Planner estimate of available data cache |
| `max_connections` | `100` | configuration file | Maximum concurrent connections |
| `TimeZone` | `Etc/UTC` | configuration file | Time zone for displaying and interpreting timestamps |

### Worker limits and parallel scans

| Setting | Value | Source | Purpose |
| --- | --- | --- | --- |
| `max_worker_processes` | `8` | default | Maximum concurrent worker processes |
| `max_parallel_workers` | `8` | default | Maximum parallel workers active at once |
| `max_parallel_workers_per_gather` | `2` | default | Maximum parallel workers per Gather or Gather Merge node |
| `min_parallel_table_scan_size` | `8MB` | default | Minimum table data for a parallel scan |
| `min_parallel_index_scan_size` | `512kB` | default | Minimum index data for a parallel scan |

### Planner cost estimates

| Setting | Value | Source | Estimated cost of |
| --- | --- | --- | --- |
| `seq_page_cost` | `1` | default | Reading a disk page sequentially |
| `random_page_cost` | `4` | default | Reading a disk page nonsequentially |
| `parallel_setup_cost` | `1000` | default | Starting workers for a parallel query |
| `parallel_tuple_cost` | `0.1` | default | Passing one row from a worker to the leader |
