-- People a buyer shares Pro with. They sign in with their own email. joined: that person signed in with it, or said yes in the app.
CREATE TABLE members (
  id TEXT PRIMARY KEY, account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, email TEXT NOT NULL,
  joined INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL, UNIQUE (account, email));
CREATE INDEX members_email ON members(email);
-- One plan at a time.
CREATE UNIQUE INDEX members_joined ON members(email) WHERE joined = 1;

-- Whose device it is: the account that signed in there. Empty: the buyer's own.
ALTER TABLE seats ADD COLUMN who TEXT;
CREATE INDEX seats_who ON seats(who);
