-- The guards, locks, reset and postcondition share one connection and transaction.
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL lock_timeout = '10s';
-- Refuse partial visibility if a role would see only some rows.
SET LOCAL row_security = off;
SELECT 1 AS connected \gset

DO $$
BEGIN
    IF current_database() <> 'postgres_lab' THEN
        RAISE EXCEPTION 'Expected postgres_lab, connected to %', current_database();
    END IF;
    IF to_regclass('public.lab_metadata') IS NULL THEN
        RAISE EXCEPTION 'Missing lab marker. Reset refused.';
    END IF;
END;
$$;

-- Keep the marker stable while checking it and clearing the fixtures.
LOCK TABLE ONLY public.lab_metadata IN SHARE MODE;
DO $$
BEGIN
    IF (SELECT array_agg(marker) FROM ONLY public.lab_metadata)
       IS DISTINCT FROM ARRAY['POSTGRES_ENGINEERING_LAB'] THEN
        RAISE EXCEPTION 'Expected exactly one valid lab marker. Reset refused.';
    END IF;
END;
$$;

-- Fail before truncation if a table is missing. ONLY excludes inherited
-- tables. A foreign key from an unrelated table blocks the reset.
LOCK TABLE ONLY public.debit_attempts, ONLY public.balance_test,
           ONLY public.statement_entries, ONLY public.accounts IN ACCESS EXCLUSIVE MODE;
DO $$
BEGIN
    IF EXISTS (
        SELECT FROM pg_class
        WHERE oid IN ('public.lab_metadata'::regclass, 'public.debit_attempts'::regclass,
                      'public.balance_test'::regclass, 'public.statement_entries'::regclass,
                      'public.accounts'::regclass)
          AND (relkind <> 'r' OR relpersistence <> 'p' OR relhassubclass OR relispartition)
    ) THEN
        RAISE EXCEPTION 'Expected ordinary, permanent lab tables. Reset refused.';
    END IF;
END;
$$;

TRUNCATE TABLE ONLY public.debit_attempts, ONLY public.balance_test,
               ONLY public.statement_entries, ONLY public.accounts;

DO $$
BEGIN
    IF EXISTS (SELECT FROM public.debit_attempts)
       OR EXISTS (SELECT FROM public.balance_test)
       OR EXISTS (SELECT FROM public.statement_entries)
       OR EXISTS (SELECT FROM public.accounts) THEN
        RAISE EXCEPTION 'Fixtures remain after reset. Rolling back.';
    END IF;
END;
$$;
COMMIT;
