-- One account per email address. Nothing here says what anybody watches.
CREATE TABLE accounts (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, created INTEGER NOT NULL);

-- A purchase of Pro. account is NULL when it was refunded without being linked, or its account was deleted after a refund:
-- the row stays so that an old receipt can't bring it back.
CREATE TABLE purchases (
  store TEXT NOT NULL, id TEXT NOT NULL, account TEXT REFERENCES accounts(id) ON DELETE SET NULL,
  test INTEGER NOT NULL DEFAULT 0, revoked INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL, PRIMARY KEY (store, id));
CREATE INDEX purchases_account ON purchases(account);

-- A signed-in device. owner: it showed the store's receipt for this account's purchase. removed: its place was taken away.
CREATE TABLE sessions (
  token TEXT PRIMARY KEY, account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, device TEXT NOT NULL,
  name TEXT NOT NULL, platform TEXT NOT NULL, owner INTEGER NOT NULL DEFAULT 0, removed INTEGER NOT NULL DEFAULT 0,
  manage_until INTEGER NOT NULL DEFAULT 0, UNIQUE (account, device));

-- The places. id is what other devices of the account get to see, never the device's own id.
CREATE TABLE seats (
  account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, device TEXT NOT NULL, id TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL, platform TEXT NOT NULL, added INTEGER NOT NULL, seen INTEGER NOT NULL, PRIMARY KEY (account, device));

CREATE TABLE codes (email TEXT NOT NULL, purpose TEXT NOT NULL, hash TEXT NOT NULL, tries INTEGER NOT NULL DEFAULT 0, expires INTEGER NOT NULL, PRIMARY KEY (email, purpose));

-- Counts requests, to slow down abuse. key is a keyed hash, not an address.
CREATE TABLE hits (key TEXT NOT NULL, at INTEGER NOT NULL);
CREATE INDEX hits_key ON hits(key, at);
