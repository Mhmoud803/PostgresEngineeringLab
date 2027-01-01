-- Run inside start.sh's transaction. Validate the Issue #3 contract before
-- trusting an existing database or writing a marker. No table is repaired.
DO $$
DECLARE
    expected RECORD;
    actual_columns TEXT;
BEGIN
    FOR expected IN
        SELECT * FROM (VALUES
            ('accounts', 'account_id bigint, display_name text'),
            ('statement_entries', 'entry_id bigint, account_id bigint, posted_at timestamp with time zone, amount_minor bigint'),
            ('balance_test', 'account_id bigint, balance_minor bigint'),
            ('debit_attempts', 'request_id text, account_id bigint, amount_minor bigint, outcome text')
        ) AS tables(name, columns)
    LOOP
        -- All application columns are required. Compare types and column order too.
        SELECT string_agg(a.attname || ' ' || format_type(a.atttypid, a.atttypmod), ', ' ORDER BY a.attnum)
        INTO actual_columns
        FROM pg_class AS t
        JOIN pg_attribute AS a ON a.attrelid = t.oid
        WHERE t.relnamespace = 'public'::regnamespace AND t.relname = expected.name
          AND t.relkind = 'r' AND t.relpersistence = 'p' AND NOT t.relispartition
          AND NOT t.relhassubclass AND a.attnum > 0 AND NOT a.attisdropped
        HAVING bool_and(a.attnotnull AND NOT a.atthasdef AND a.attidentity = '');

        IF actual_columns IS DISTINCT FROM expected.columns OR EXISTS (
            SELECT FROM pg_constraint
            WHERE conrelid = to_regclass('public.' || expected.name)
              AND (NOT convalidated OR NOT conenforced)
        ) THEN
            RAISE EXCEPTION 'Missing or incompatible public.% (expected NOT NULL columns: %)',
                expected.name, expected.columns;
        END IF;
    END LOOP;

    -- Compare PostgreSQL 18 definitions, not just names. A same-name CHECK
    -- with a different predicate is not the constraint from schema.sql.
    FOR expected IN
        SELECT * FROM (VALUES
            ('accounts', 'accounts_pkey', 'PRIMARY KEY (account_id)'),
            ('statement_entries', 'statement_entries_pkey', 'PRIMARY KEY (entry_id)'),
            ('statement_entries', 'statement_entries_account_id_fkey',
             'FOREIGN KEY (account_id) REFERENCES public.accounts(account_id)'),
            ('statement_entries', 'statement_entries_amount_minor_nonzero', 'CHECK ((amount_minor <> 0))'),
            ('balance_test', 'balance_test_pkey', 'PRIMARY KEY (account_id)'),
            ('balance_test', 'balance_test_balance_minor_nonnegative', 'CHECK ((balance_minor >= 0))'),
            ('debit_attempts', 'debit_attempts_pkey', 'PRIMARY KEY (request_id)'),
            ('debit_attempts', 'debit_attempts_account_id_fkey',
             'FOREIGN KEY (account_id) REFERENCES public.balance_test(account_id)'),
            ('debit_attempts', 'debit_attempts_amount_minor_positive', 'CHECK ((amount_minor > 0))'),
            ('debit_attempts', 'debit_attempts_outcome_valid',
             $check$CHECK ((outcome = ANY (ARRAY['approved'::text, 'rejected'::text])))$check$)
        ) AS constraints(table_name, name, definition)
    LOOP
        IF NOT EXISTS (
            SELECT FROM pg_constraint
            WHERE conrelid = ('public.' || expected.table_name)::regclass
              AND conname = expected.name AND convalidated AND conenforced
              AND pg_get_constraintdef(oid) = expected.definition
        ) THEN
            RAISE EXCEPTION 'Missing or incompatible constraint %', expected.name;
        END IF;
    END LOOP;
END;
$$;

\if :initialize
    -- CREATE deliberately fails if any marker object already exists.
    CREATE TABLE public.lab_metadata (
        marker TEXT PRIMARY KEY CHECK (marker = 'POSTGRES_ENGINEERING_LAB')
    );
    INSERT INTO public.lab_metadata (marker) VALUES ('POSTGRES_ENGINEERING_LAB');
\endif

DO $$
BEGIN
    IF to_regclass('public.lab_metadata') IS NULL THEN
        RAISE EXCEPTION 'Missing lab marker. Verify the existing Issue #3 lab before using --adopt.';
    END IF;
    IF NOT EXISTS (
        SELECT FROM pg_class WHERE oid = 'public.lab_metadata'::regclass
        AND relkind = 'r' AND relpersistence = 'p' AND NOT relhassubclass AND NOT relispartition
    ) OR (SELECT array_agg(marker) FROM ONLY public.lab_metadata)
       IS DISTINCT FROM ARRAY['POSTGRES_ENGINEERING_LAB'] THEN
        RAISE EXCEPTION 'Expected exactly one valid lab marker';
    END IF;
END;
$$;
