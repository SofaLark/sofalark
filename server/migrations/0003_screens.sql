-- Screens bought on top of the first five, each time one or more. account is NULL like in purchases: refunded without being linked.
CREATE TABLE screens (
  store TEXT NOT NULL, id TEXT NOT NULL, account TEXT REFERENCES accounts(id) ON DELETE SET NULL, count INTEGER NOT NULL,
  test INTEGER NOT NULL DEFAULT 0, revoked INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL, PRIMARY KEY (store, id));
CREATE INDEX screens_account ON screens(account);
