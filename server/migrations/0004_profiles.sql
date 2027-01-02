-- Watch profiles within a plan ("Owen", "Kids"). Each carries its own history, so sharing Pro or signing in at two
-- places never mixes one person's watching into another's. account is the plan (the Pro household); deleting the
-- account removes its profiles. The history a profile holds hangs off this and is added in a later migration.
CREATE TABLE profiles (
  id TEXT PRIMARY KEY, account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  name TEXT NOT NULL, created INTEGER NOT NULL);
CREATE INDEX profiles_account ON profiles(account);
