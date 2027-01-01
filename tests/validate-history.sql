-- psql -X -v ON_ERROR_STOP=1 -f tests/validate-history.sql
-- Check, fingerprint and summarize a single consistent snapshot.
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL row_security = off;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL DateStyle = 'ISO, YMD';
SET LOCAL client_min_messages = NOTICE;

DO $$
DECLARE
    first_post TIMESTAMPTZ;
    last_post TIMESTAMPTZ;
BEGIN
    IF EXISTS (
        SELECT FROM public.statement_entries AS e
        LEFT JOIN public.accounts AS a USING (account_id)
        WHERE a.account_id IS NULL
    ) THEN
        RAISE EXCEPTION 'Orphan statement entry';
    END IF;
    IF EXISTS (SELECT FROM public.statement_entries WHERE amount_minor = 0) THEN
        RAISE EXCEPTION 'Zero movement in statement history';
    END IF;
    SELECT min(posted_at), max(posted_at) INTO first_post, last_post
    FROM public.statement_entries;
    IF first_post IS DISTINCT FROM TIMESTAMPTZ '2026-01-01 00:00:00+00'
       OR last_post IS DISTINCT FROM TIMESTAMPTZ '2026-01-12 13:46:39+00' THEN
        RAISE EXCEPTION 'Unexpected posting range from % to %', first_post, last_post;
    END IF;
    RAISE NOTICE 'PASS no orphans or zero movements, posting range % to %', first_post, last_post;
END;
$$;

-- Reuse the full cardinality, per-account and boundary assertions.
\ir skew.sql

-- Canonical UTF-8 records in primary-key order, with tabs between fields
-- and a final LF on each row. Epoch microseconds preserve all timestamp bits.
DO $$
DECLARE
    accounts_hash TEXT;
    entries_hash TEXT;
BEGIN
    SELECT encode(sha256(convert_to(string_agg(
        account_id || E'\t' || display_name || E'\n', '' ORDER BY account_id
    ), 'UTF8')), 'hex') INTO accounts_hash FROM public.accounts;
    IF accounts_hash IS DISTINCT FROM 'f9b1dd71a26850c134f3c63ac47bda290c03be2db816b8c1a931d15f57e0695c' THEN
        RAISE EXCEPTION 'Account fingerprint mismatch, got %', accounts_hash;
    END IF;

    SELECT encode(sha256(convert_to(string_agg(
        entry_id || E'\t' || account_id || E'\t' ||
        (extract(epoch FROM posted_at) * 1000000)::bigint || E'\t' || amount_minor || E'\n',
        '' ORDER BY entry_id
    ), 'UTF8')), 'hex') INTO entries_hash FROM public.statement_entries;
    IF entries_hash IS DISTINCT FROM '2313c92c6d5c33418fc814a5e54c3728dadbd2f88b9e0de267189118a7fe45c0' THEN
        RAISE EXCEPTION 'Statement fingerprint mismatch, got %', entries_hash;
    END IF;
    RAISE NOTICE 'PASS accounts_sha256=% entries_sha256=%', accounts_hash, entries_hash;
END;
$$;

COPY (
    WITH per_account AS (
        SELECT a.account_id, count(e.entry_id) AS entries,
               min(e.posted_at) AS first_post, max(e.posted_at) AS last_post,
               CASE a.account_id WHEN 1 THEN 'heavy' WHEN 2 THEN 'light'
                    WHEN 10000 THEN 'empty' ELSE 'ordinary' END AS cohort
        FROM public.accounts AS a
        LEFT JOIN public.statement_entries AS e USING (account_id)
        GROUP BY a.account_id
    )
    SELECT cohort, min(account_id) AS first_id, max(account_id) AS last_id,
           count(*) AS accounts, sum(entries) AS entries,
           min(entries) AS min_entries, max(entries) AS max_entries,
           min(first_post) AS first_utc, max(last_post) AS last_utc
    FROM per_account GROUP BY cohort ORDER BY min(account_id)
) TO STDOUT WITH (FORMAT csv, HEADER);
COMMIT;
