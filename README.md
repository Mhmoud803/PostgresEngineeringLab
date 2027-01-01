# PostgreSQL Engineering Lab

This lab studies two questions for a digital wallet. **All records are synthetic.**

- **Latest 50 transfers.** How can we fetch one account's newest 50 entries quickly? Sort by `posted_at DESC, entry_id DESC` so larger IDs win timestamp ties. Compare the read benefit of each index with its storage and insert costs.
- **Two concurrent debits.** Two requests each try to spend EGP 800 from a balance of EGP 1,000. Can both be approved? Check the recorded decisions as well as the final balance. Two stale writes can leave EGP 200 even when both requests were approved.

## Start the lab

Use Bash 4+, standard shell tools (including awk), Docker and Docker Compose v2
with `up --wait --wait-timeout`. Start the Docker daemon first. The PostgreSQL 18
image provides the server and clients. No host database, client or published
port is needed.

From the repository root, create a private, untracked `.env` **only if it does
not already exist**. Replace the placeholder with a unique local password.
Keep the original settings for an existing volume.

```dotenv
POSTGRES_USER=lab
POSTGRES_DB=postgres_lab
POSTGRES_PASSWORD=replace_with_a_unique_local_password
```

```sh
./scripts/start.sh
```

Startup waits up to 60 seconds for the Compose health check, connects over
the container's local socket and runs `SELECT 1`. It checks the server major
version and the actual database name. On a new project volume it checks for
an empty database, applies [the schema](sql/schema.sql) and writes the
`POSTGRES_ENGINEERING_LAB` marker to `public.lab_metadata` in one transaction.
On subsequent starts it validates the tables, column types, required columns,
constraint definitions and marker without reapplying the schema or resetting data.

### Existing volumes and Issue #3 labs

An existing volume is never automatically marked. First confirm that the
Compose project and its volume belong to this disposable lab. Inspect the
database and its tables before choosing either initialization command.

```sh
docker compose up -d --wait --wait-timeout 60 postgres
docker compose exec -T postgres sh -c 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres_lab' <<'SQL'
SELECT current_database(), current_user;
\dt public.*
SQL
```

- For a known **unmarked Issue #3 lab**, run `./scripts/start.sh --adopt` once.
  It verifies the existing application schema before adding the marker.
  Adoption authorizes future resets of all rows in the four tables.
- For a verified **empty** lab volume, including an interrupted first setup,
  run `./scripts/start.sh --init-empty` once. This refuses a nonempty schema.
- If the database is unfamiliar, incomplete or contains real data, stop.
  Neither option repairs an existing marker. Use ordinary startup thereafter.

## Reset synthetic fixtures

**Warning: this deletes every row in all four fixture tables.** Stop active
experiments first and run this only on a dedicated synthetic lab.

```sh
./scripts/reset.sh
```

Reset requires a running service. It checks that `current_database()` is
exactly `postgres_lab` and locks the metadata table to verify exactly one
valid marker. In the same transaction it locks and truncates only
`public.debit_attempts`, `public.balance_test`, `public.statement_entries`
and `public.accounts`. It checks all four are empty before committing.
An error rolls everything back. Definitions, constraints, indexes, metadata
and unrelated tables remain in place. Reset never creates a marker.

## Small statement fixture

Use this synthetic dataset to check the 50-entry boundary, account isolation
and empty statements. Each build produces the same three accounts and 57
entries. Both active accounts have credits and debits in integer EGP minor
units (piastres). No amount is zero.

| Account | Entries | Entry IDs | Posting times (UTC) |
| --- | ---: | --- | --- |
| 1 | 55 | 1–55 | All at 09:00 on 2026-01-01 |
| 2 | 2 | 56, 57 | 09:00 on 2026-01-02 and 2026-01-03 respectively |
| 3 | 0 | None | No history |

All 55 entries for account 1 tie across the cutoff. With larger IDs winning
ties, the first 50 should run from 55 down to 6, leaving IDs 1–5 out.
Sorting by timestamp alone cannot determine which five to exclude. Both
entries for account 2 are newer, so a missing account filter is visible.
Account 3 distinguishes an empty statement from a missing account.
The seed inserts even IDs before odd IDs for account 1 and 57 before 56
for account 2. Always specify the desired order when reading rows.

### Seed or rebuild

After startup, stop active experiments. **This replaces every row in
`public.accounts` and `public.statement_entries`.** Run the same command
from the repository root for the first seed and each rebuild.

```sh
docker compose exec -T postgres sh -c 'exec psql -X -v ON_ERROR_STOP=1 -h /var/run/postgresql -U "$POSTGRES_USER" -d postgres_lab' < sql/small-fixture.sql
```

The [seed](sql/small-fixture.sql) checks for `postgres_lab` and locks and
verifies the existing lab marker. It never creates or repairs a marker.
It locks both statement tables exclusively and rebuilds them in one
transaction. An external foreign key blocks the rebuild. Errors roll back
all changes. Balances, debit attempts, metadata and unrelated tables stay
intact. Use only a dedicated synthetic lab. The full reset also clears
concurrency data.

### Check the fixture

Run the [20 assertions](tests/small-fixture.sql) after seeding. The client
mounts both directories read-only so psql can include the actual seed.
The suite checks the current rows, rebuilds inside a transaction, compares
complete rows, constraints and indexes, then rolls back its changes.

```sh
docker compose run --rm --no-deps -v "$PWD/sql:/lab/sql:ro" -v "$PWD/tests:/lab/tests:ro" postgres \
  sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" exec psql -X -v ON_ERROR_STOP=1 -h postgres -U "$POSTGRES_USER" -d postgres_lab -f /lab/tests/small-fixture.sql'
```

Expect `All 20 small fixture tests passed.` and `ROLLBACK`.

### Read the latest 50

Pass a bigint account ID to [the statement query](sql/latest-50.sql).
It returns the entry ID, posting timestamp and signed amount in piastres.
After seeding the small fixture, run

```sh
docker compose exec -T postgres sh -c 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres_lab -v account_id=1' < sql/latest-50.sql
./tests/statements.sh
```

The test compares counts and IDs in server order against
[fixed expectations](tests/expected-statements.txt), including unknown
account 99999. It repeats the checks with ascending insertion order inside
rolled-back transactions. The existing fixture stays intact.

### Repeat the statement smoke test

Both commands start the lab and **replace all statement data** with the
small fixture. Use a dedicated lab with no active experiments.

```sh
./scripts/smoke.sh
./tests/repeat-smoke.sh
```

The second command runs the first twice, records both exit statuses and
compares the ordered results. It sends a copy of the query with `LIMIT 49`
to a test connection and requires a failure for account 1. It then reruns
the unchanged query. See the [captured transcript](results/smoke.txt).

## Scale fixtures

After `./scripts/start.sh`, choose one command. Each **replaces all account
and statement rows** in the marked lab. Finish active experiments first.
The small and scale seeds are independent and leave debit data intact.

| Command | Accounts | Entries | Purpose |
| --- | ---: | ---: | --- |
| `./scripts/seed.sh small` | 3 | 57 | Statement correctness |
| `./scripts/seed.sh dev` | 100 | 10,000 | Reduced development run |
| `./scripts/seed.sh full` | 10,000 | 1,000,000 | Full workload |

The [generator](sql/generate-history.sql) assigns explicit ascending IDs.
Change the `assignments` and `postings` expressions to vary ownership and
timestamps independently. Load notices include the mode, target counts,
seed, UTC origin and elapsed milliseconds from truncation through count
checks, excluding commit. See [sample loads](results/scale.txt).
Only the generator and compact evidence belong in Git. Keep exports in
the ignored `data/` directory.

Run `./tests/scale.sh` to check all three sizes and finish on the small
fixture with the statement checks. Run `./scripts/smoke.sh` to restore
the small fixture and verify it at any time.

### Full history distribution

Every fifth entry belongs to account 1. Account 2 gets the first 12
remaining entries. Cycle the rest over accounts 3–9,999 in ascending
order, so the first 228 ordinary accounts each receive one extra entry.

| Population | Account IDs | Entries per account | Total entries |
| --- | --- | ---: | ---: |
| Heavy | 1 | 200,000 | 200,000 |
| Light | 2 | 12 | 12 |
| Ordinary | 3–230 | 81 | 18,468 |
| Ordinary | 231–9,999 | 80 | 781,520 |
| Empty | 10,000 | 0 | 0 |

Use account 3 as the ordinary example. The newest 100 heavy entries
share the final timestamp. The latest 50 IDs should descend from
1,000,000 to 999,755 in steps of five. Development mode keeps the same
rules with account 100 empty and 2,000 heavy entries.

```sh
./scripts/seed.sh full
./tests/skew.sh
```

The [skew test](tests/skew.sql) checks every account including the empty
one. Its shell runner also checks the actual statement query's output.

### Validate and reproduce full history

Run the read-only validator on a full load. It checks totals, all cohort
sizes, the latest tie, orphan rows, zero movements, posting bounds and
both ordered SHA-256 fingerprints in one repeatable-read snapshot. It
prints [the distribution](results/distribution.csv) as CSV on stdout.
A broken rule produces an error on stderr and a nonzero exit status.

```sh
./scripts/seed.sh full
./scripts/validate-history.sh
./tests/history.sh
```

The last command **replaces statement data three times**. A copy of the
generator with amount seed 43 must fail the statement fingerprint check.
Two normal full rebuilds must then match the same reference fingerprints
and produce identical CSV. The test leaves the second valid full load
in place. See [the captured runs](results/history.txt).

For the reference dataset, account and entry IDs start at 1 and increase
by one. Posting times advance one second per entry from 2026-01-01
00:00:00 UTC through 2026-01-12 13:46:39 UTC, with the heavy tie described
above. The amount magnitude in piastres is
`1 + (37 * entry_id + 42) % 100000`. Every third entry is negative.

The [validator](tests/validate-history.sql) hashes each table separately.
It uses primary-key order, UTF-8, tab-separated fields and an LF after
each row. Accounts use ID and display name. Entries use entry ID, account
ID, posting time in Unix microseconds and signed amount. The references
were cross-checked with ordered PostgreSQL text exports and `sha256sum`.
The in-memory aggregation is sized for this million-row lab.

## Verify and stop

Run the startup, adoption and reset checks with a separate Compose project
and a new volume. The suite removes only its own test resources on exit.

```sh
./tests/setup.sh
```

To run the 31 constraint tests against the running lab, use the command
below. Their fixtures and temporary helpers are rolled back.

```sh
docker compose exec -T postgres sh -c 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres_lab' < tests/constraints.sql
```

Stop the service and retain the volume with `docker compose stop postgres`.

### Troubleshooting

- **Configuration or login failure.** Check all three variables and the
  original credentials for the volume. Editing `.env` does not change an
  initialized database's users or passwords.
- **Readiness timeout.** Check `docker compose ps` and
  `docker compose logs --tail 50 postgres`, then retry startup.
- **Missing marker or incompatible schema.** Confirm the project and volume.
  Follow the existing-volume instructions only if the lab is yours. Compare
  the schema with `sql/schema.sql` before attempting any manual repairs.
- **Lock timeout or dependent table.** Finish active transactions and check
  foreign keys from other tables. The reset never follows dependencies to
  clear unrelated tables.

## Add an experiment

Copy the [experiment template](docs/experiment-template.md) into the relevant folder under [experiments](experiments/). Start with the [tied timestamps example](experiments/plans-and-indexes/tied-timestamps.md) for a runnable check that needs no tables.

| What to save | Where it belongs |
| --- | --- |
| Experiment notes and scripts used only by that experiment | [experiments/](experiments/), grouped by topic |
| Shared schema, synthetic fixtures and assertions | [sql/](sql/) |
| Benchmark runner and repeatable workloads | [benchmarks/](benchmarks/) and [benchmarks/queries/](benchmarks/queries/) |
| Compact evidence, query plans and timing samples | [results/](results/), [results/plans/](results/plans/) and [results/measurements.csv](results/measurements.csv) |
| Machine settings and engineering decisions | [Environment](docs/environment.md) and [wallet decisions](docs/wallet-decisions.md) |

Link scripts and evidence from the experiment using relative paths. Keep credentials in `.env`, local database volumes in `volumes/` and generated datasets in `data/`. Commit the generator so others can rebuild the data.
