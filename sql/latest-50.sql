-- psql -X -v ON_ERROR_STOP=1 -v account_id=1 -f sql/latest-50.sql
SELECT entry_id, posted_at, amount_minor
FROM public.statement_entries
WHERE account_id = :'account_id'::bigint
ORDER BY posted_at DESC, entry_id DESC
LIMIT 50;
