-- A profile's watch history, one row per title or channel within a source. `source` is the device-made fingerprint
-- (a hash of the provider's address + username), never the address itself. Last-writer-wins by `at`, so a profile's
-- own phone and TV reconcile instead of clobbering. Deleting the profile removes its history.
CREATE TABLE history (
  profile TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  source TEXT NOT NULL,          -- opaque source fingerprint
  item TEXT NOT NULL,            -- the provider's title or channel id
  fav INTEGER NOT NULL DEFAULT 0,      -- 1 = favourite (0 is a tombstone once it was one)
  place REAL NOT NULL DEFAULT 0,       -- resume position in seconds
  done INTEGER NOT NULL DEFAULT 0,     -- 1 = watched to the end
  length REAL NOT NULL DEFAULT 0,      -- total length, for the progress bar
  kind TEXT NOT NULL DEFAULT '',       -- 'live' | 'movie' | 'series'
  episode TEXT,                        -- JSON pointer {season,number,id,title} for a series' continue-watching, else NULL
  seen INTEGER NOT NULL DEFAULT 0,     -- when it was last watched (orders continue-watching and recent channels)
  at INTEGER NOT NULL,                 -- when this row last changed on a device; the last-writer-wins key
  PRIMARY KEY (profile, source, item));
CREATE INDEX history_recent ON history(profile, source, at);
