-- All monetary values use integer EGP minor units (piastres). 100 piastres = 1 EGP.

-- Accounts whose transaction history appears on statements.
CREATE TABLE accounts (
    account_id BIGINT,
    display_name TEXT NOT NULL,

    CONSTRAINT accounts_pkey PRIMARY KEY (account_id)
);

-- Signed amounts posted to each account for statement queries.
CREATE TABLE statement_entries (
    entry_id BIGINT,
    account_id BIGINT NOT NULL,
    posted_at TIMESTAMPTZ NOT NULL,
    amount_minor BIGINT NOT NULL,

    CONSTRAINT statement_entries_pkey PRIMARY KEY (entry_id),
    CONSTRAINT statement_entries_account_id_fkey
        FOREIGN KEY (account_id) REFERENCES accounts (account_id),
    CONSTRAINT statement_entries_amount_minor_nonzero CHECK (amount_minor <> 0)
);

-- Independent account balances for concurrent debit experiments.
CREATE TABLE balance_test (
    account_id BIGINT,
    balance_minor BIGINT NOT NULL,

    CONSTRAINT balance_test_pkey PRIMARY KEY (account_id),
    CONSTRAINT balance_test_balance_minor_nonnegative CHECK (balance_minor >= 0)
);

-- Requested amount and outcome of each debit in the concurrency experiments.
CREATE TABLE debit_attempts (
    request_id TEXT,
    account_id BIGINT NOT NULL,
    amount_minor BIGINT NOT NULL,
    outcome TEXT NOT NULL,

    CONSTRAINT debit_attempts_pkey PRIMARY KEY (request_id),
    CONSTRAINT debit_attempts_account_id_fkey
        FOREIGN KEY (account_id) REFERENCES balance_test (account_id),
    CONSTRAINT debit_attempts_amount_minor_positive CHECK (amount_minor > 0),
    CONSTRAINT debit_attempts_outcome_valid CHECK (outcome IN ('approved', 'rejected'))
);
