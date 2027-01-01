-- Run via scripts/seed.sh dev|full. Missing or unknown modes cannot clear data.
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL lock_timeout = '10s';
SET LOCAL row_security = off;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL lab.history_mode = :'mode';

DO $$
DECLARE
    mode CONSTANT TEXT := current_setting('lab.history_mode');
    seed CONSTANT INTEGER := 42;
    origin CONSTANT TIMESTAMPTZ := TIMESTAMPTZ '2026-01-01 00:00:00+00';
    account_target INTEGER;
    entry_target INTEGER;
    started TIMESTAMPTZ;
BEGIN
    CASE mode
        WHEN 'dev' THEN
            account_target := 100;
            entry_target := 10000;
            RAISE NOTICE 'Reduced development scale';
        WHEN 'full' THEN
            account_target := 10000;
            entry_target := 1000000;
        ELSE RAISE EXCEPTION 'Expected dev or full, got %', mode;
    END CASE;

    -- Use the small fixture's target checks and lock order. Hold the marker
    -- and both statement tables until the cardinality checks succeed.
    IF current_database() <> 'postgres_lab' THEN
        RAISE EXCEPTION 'Expected postgres_lab, connected to %', current_database();
    END IF;
    IF to_regclass('public.lab_metadata') IS NULL THEN
        RAISE EXCEPTION 'Missing lab marker. History rebuild refused.';
    END IF;
    LOCK TABLE ONLY public.lab_metadata IN SHARE MODE;
    IF (SELECT array_agg(marker) FROM ONLY public.lab_metadata)
       IS DISTINCT FROM ARRAY['POSTGRES_ENGINEERING_LAB'] THEN
        RAISE EXCEPTION 'Expected exactly one valid lab marker. History rebuild refused.';
    END IF;
    LOCK TABLE ONLY public.statement_entries, ONLY public.accounts IN ACCESS EXCLUSIVE MODE;
    IF EXISTS (
        SELECT FROM pg_class
        WHERE oid IN ('public.lab_metadata'::regclass, 'public.statement_entries'::regclass,
                      'public.accounts'::regclass)
          AND (relkind <> 'r' OR relpersistence <> 'p' OR relhassubclass OR relispartition)
    ) THEN
        RAISE EXCEPTION 'Expected ordinary, permanent lab tables. History rebuild refused.';
    END IF;

    started := clock_timestamp();
    TRUNCATE TABLE ONLY public.statement_entries, ONLY public.accounts;

    INSERT INTO public.accounts (account_id, display_name)
    SELECT id, 'Synthetic account ' || id
    FROM generate_series(1, account_target) AS accounts(id)
    ORDER BY id;

    -- Keep ownership and posting rules separate from IDs and signed piastres.
    WITH numbered AS (
        -- Every fifth ID belongs to account 1. Number the remaining IDs
        -- consecutively to give account 2 the first 12 non-heavy entries.
        SELECT id, id - id / 5 AS nonheavy_no
        FROM generate_series(1, entry_target) AS entries(id)
    ), assignments AS (
        SELECT id, CASE
            WHEN id % 5 = 0 THEN 1
            WHEN nonheavy_no <= 12 THEN 2
            -- Round robin from account 3. Reserve the final account as empty.
            ELSE 3 + (nonheavy_no - 13) % (account_target - 3)
        END AS owner_id
        FROM numbered
    ), postings AS (
        -- Move just the final 100 heavy postings to the last second.
        SELECT id, owner_id, origin + (CASE
            WHEN owner_id = 1 AND id > entry_target - 500 THEN entry_target
            ELSE id
        END - 1) * INTERVAL '1 second' AS posted
        FROM assignments
    )
    INSERT INTO public.statement_entries (entry_id, account_id, posted_at, amount_minor)
    SELECT id, owner_id, posted,
           (1 + (37 * id + seed) % 100000) * CASE WHEN id % 3 = 0 THEN -1 ELSE 1 END
    FROM postings ORDER BY id;

    IF (SELECT count(*) FROM public.accounts) <> account_target
       OR (SELECT count(*) FROM public.statement_entries) <> entry_target THEN
        RAISE EXCEPTION 'Unexpected history cardinality. Rolling back.';
    END IF;
    RAISE NOTICE 'mode=% accounts=% entries=% seed=% origin=% timezone=UTC order=entry_id_ASC load_ms=%',
        mode, account_target, entry_target, seed, origin,
        round(extract(epoch FROM clock_timestamp() - started) * 1000, 1);
END;
$$;
COMMIT;
