-- Release year and album track number, read from the files' tags on the next scan.
ALTER TABLE tracks ADD COLUMN year INTEGER NOT NULL DEFAULT 0;
ALTER TABLE tracks ADD COLUMN track INTEGER NOT NULL DEFAULT 0;
