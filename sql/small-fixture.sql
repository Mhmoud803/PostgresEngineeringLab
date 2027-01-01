-- One atomic statement, also usable inside the test suite's rollback transaction.
DO $$
BEGIN
    SET LOCAL search_path = pg_catalog, pg_temp;
    SET LOCAL lock_timeout = '10s';
    SET LOCAL row_security = off;

    -- Match the target and marker guards in reset.sql, without a full reset.
    IF current_database() <> 'postgres_lab' THEN
        RAISE EXCEPTION 'Expected postgres_lab, connected to %', current_database();
    END IF;
    IF to_regclass('public.lab_metadata') IS NULL THEN
        RAISE EXCEPTION 'Missing lab marker. Fixture rebuild refused.';
    END IF;

    LOCK TABLE ONLY public.lab_metadata IN SHARE MODE;
    IF (SELECT array_agg(marker) FROM ONLY public.lab_metadata)
       IS DISTINCT FROM ARRAY['POSTGRES_ENGINEERING_LAB'] THEN
        RAISE EXCEPTION 'Expected exactly one valid lab marker. Fixture rebuild refused.';
    END IF;

    LOCK TABLE ONLY public.statement_entries, ONLY public.accounts IN ACCESS EXCLUSIVE MODE;
    IF EXISTS (
        SELECT FROM pg_class
        WHERE oid IN ('public.lab_metadata'::regclass, 'public.statement_entries'::regclass,
                      'public.accounts'::regclass)
          AND (relkind <> 'r' OR relpersistence <> 'p' OR relhassubclass OR relispartition)
    ) THEN
        RAISE EXCEPTION 'Expected ordinary, permanent lab tables. Fixture rebuild refused.';
    END IF;

    TRUNCATE TABLE ONLY public.statement_entries, ONLY public.accounts;

    INSERT INTO public.accounts (account_id, display_name) VALUES
        (2, 'Two movements'), (1, 'Timestamp tie'), (3, 'Empty statement');

    -- Even IDs first. Every movement has a distinct magnitude in piastres.
    INSERT INTO public.statement_entries (entry_id, account_id, posted_at, amount_minor)
    SELECT id, 1, TIMESTAMPTZ '2026-01-01 09:00:00+00',
           CASE WHEN id % 2 = 0 THEN -100 * id ELSE 100 * id END
    FROM generate_series(1, 55) AS entries(id)
    ORDER BY id % 2, id;

    -- Both rows would intrude on account 1's statement without an account filter.
    INSERT INTO public.statement_entries (entry_id, account_id, posted_at, amount_minor) VALUES
        (57, 2, TIMESTAMPTZ '2026-01-03 09:00:00+00', 5700),
        (56, 2, TIMESTAMPTZ '2026-01-02 09:00:00+00', -5600);

    IF (SELECT count(*) FROM public.accounts) <> 3
       OR (SELECT count(*) FROM public.statement_entries) <> 57 THEN
        RAISE EXCEPTION 'Incomplete small fixture. Rolling back.';
    END IF;
END;
$$;
