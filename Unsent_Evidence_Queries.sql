-- Read-only verification queries for the Unsent database.
-- Run each statement after creating unsent_db.

-- 1. MySQL server version
SELECT VERSION() AS mysql_version;

-- 2. Tables in the project schema
SHOW TABLES FROM unsent_db;

-- 3. Public feed view
SELECT publication_id, published_at, title, body
FROM unsent_db.v_public_feed
ORDER BY published_at DESC;

-- 4. Moderation queue view
SELECT publication_id, published_at, open_reports
FROM unsent_db.v_moderation_queue
ORDER BY open_reports DESC;
