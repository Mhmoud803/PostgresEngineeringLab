-- Full workload only. Expected counts are independent of the generator's CTEs.
DO $$
DECLARE
    mismatch RECORD;
    latest TIMESTAMPTZ;
    tied BIGINT[];
BEGIN
    IF (SELECT count(*) FROM public.accounts) <> 10000
       OR (SELECT count(*) FROM public.statement_entries) <> 1000000 THEN
        RAISE EXCEPTION 'Expected 10000 accounts and 1000000 entries in full mode';
    END IF;

    -- 799988 = 9997 * 80 + 228. Account 3 gets the first remainder row.
    WITH actual AS (
        SELECT a.account_id, count(e.entry_id) AS entries
        FROM public.accounts AS a
        LEFT JOIN public.statement_entries AS e USING (account_id)
        GROUP BY a.account_id
    ), expected AS (
        SELECT id, CASE
            WHEN id = 1 THEN 200000
            WHEN id = 2 THEN 12
            WHEN id <= 230 THEN 81
            WHEN id <= 9999 THEN 80
            ELSE 0
        END AS entries
        FROM generate_series(1, 10000) AS ids(id)
    )
    SELECT x.id, x.entries AS wanted, a.entries AS found INTO mismatch
    FROM expected AS x LEFT JOIN actual AS a ON a.account_id = x.id
    WHERE x.entries IS DISTINCT FROM a.entries
    ORDER BY x.id LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'Cohort count for account % expected %, got %',
            mismatch.id, mismatch.wanted, mismatch.found;
    END IF;
    RAISE NOTICE 'PASS heavy=200000 light=12 ordinary=799988 empty=0';

    SELECT max(posted_at) INTO latest FROM public.statement_entries WHERE account_id = 1;
    SELECT array_agg(entry_id ORDER BY entry_id DESC) INTO tied
    FROM public.statement_entries WHERE account_id = 1 AND posted_at = latest;
    IF tied IS DISTINCT FROM ARRAY(SELECT generate_series(1000000, 999505, -5)::bigint) THEN
        RAISE EXCEPTION 'Expected the newest 100 heavy IDs tied at the maximum timestamp';
    END IF;
    RAISE NOTICE 'PASS newest 100 heavy entries tied, all previous entries older';
END;
$$;
