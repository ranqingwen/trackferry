-- Release year and album track number, read from the files' tags on the next scan.
-- A database that ran the pre-1.17 fork already applied this one, under this number:
-- upstream's playlist_progress moves to 0019, so neither is skipped and neither runs twice.
ALTER TABLE tracks ADD COLUMN year INTEGER NOT NULL DEFAULT 0;
ALTER TABLE tracks ADD COLUMN track INTEGER NOT NULL DEFAULT 0;
