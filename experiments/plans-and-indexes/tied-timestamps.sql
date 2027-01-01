WITH entries AS (
    SELECT entry_id, TIMESTAMPTZ '2025-01-01 00:00:00+00' AS posted_at
    FROM generate_series(1, 55) AS ids(entry_id)
)
SELECT entry_id
FROM entries
ORDER BY posted_at DESC, entry_id :direction
LIMIT 50;
