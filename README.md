# PostgreSQL Engineering Lab

This lab studies two questions for a digital wallet. **All records are synthetic.**

- **Latest 50 transfers.** How can we fetch one account's newest 50 entries quickly? Sort by `posted_at DESC, entry_id DESC` so larger IDs win timestamp ties. Compare the read benefit of each index with its storage and insert costs.
- **Two concurrent debits.** Two requests each try to spend EGP 800 from a balance of EGP 1,000. Can both be approved? Check the recorded decisions as well as the final balance. Two stale writes can leave EGP 200 even when both requests were approved.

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
