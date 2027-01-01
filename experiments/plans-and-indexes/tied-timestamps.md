# Which entries survive a tie at the 50-row cutoff?

## Question

When all timestamps match, which sort direction keeps the 50 largest IDs?

## Prediction

Ascending ID order will drop the five largest IDs. Descending order will keep them.

## Controls

The [query](tied-timestamps.sql) generates 55 synthetic entries for one account,
with IDs 1 through 55 and one shared timestamp. Both runs use the same timestamp
ordering, a limit of 50 and one connection at a time.

## One change

Switch the secondary sort key, `entry_id`, from `ASC` to `DESC`.

## Commands

From the repository root, with `psql` configured to connect to a local lab
database, run the following commands. Each statement generates its own rows
and leaves no tables to reset.

```sh
psql -XAt -v ON_ERROR_STOP=1 -v direction=ASC -f experiments/plans-and-indexes/tied-timestamps.sql
psql -XAt -v ON_ERROR_STOP=1 -v direction=DESC -f experiments/plans-and-indexes/tied-timestamps.sql
```

## Assertions

Each run must print exactly 50 consecutive IDs. Expect 1 through 50 in the
first run and 55 down to 6 in the second. Only the second sequence satisfies
the [latest-50 rule](../../README.md).

## Observations

On PostgreSQL 16.15, one run per direction produced the following results.
Every ID matched its expected position. No timings were collected.

| ID order | Rows returned | Observed IDs | Latest-50 rule |
| --- | ---: | --- | --- |
| Ascending | 50 | 1 through 50 | Failed |
| Descending | 50 | 55 down to 6 | Passed |

## Decision

Use `ORDER BY posted_at DESC, entry_id DESC` for account statements. The
ascending variant left out IDs 51 through 55. This check establishes the
required order. Choosing an index still requires [plans](../../results/plans/)
and [measurements](../../results/measurements.csv) on a larger fixture.
