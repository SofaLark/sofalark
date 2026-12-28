# Sofalark's sign-in

Optional. Lets the buyer use one Pro on five phones, whichever Apple Account (later: Google account) they have.
Without a sign-in the app never talks to this server; the list of devices is then in the buyer's iCloud.

- **Sign in** with an email address and a 6-digit code. No passwords.
- **Sharing** (since 2026-12-28): the buyer types the email of somebody they share with (4 people at most, 5 devices in all, `members` table). Nothing is emailed then; the app offers a text to send. That person signs in with their own email and own code, and is on the buyer's plan. The buyer sees everybody's phones, names and addresses, and can remove a phone or a person; a person sees only their own phones and part of the buyer's address, and can leave. Somebody's own Pro always goes before a shared one; an address is on one shared plan at a time.
- **Signed in with the buyer's own email** = the buyer, on every such phone (apps that send `v: 2`). Apps before 1.4.0 don't send it and keep the old rules: there a code could be read out to somebody else, and changing things needed a second code.
- **Who bought it** is shown by the App Store's signed receipt, checked here against Apple's root certificate (`src/apple.js`). A purchase belongs to one email at a time; moving it switches the old one off, so there are never two sets of five.
- **The buyer's other iPhones** join with that receipt and nothing to type, once iCloud says the purchase is used with a sign-in.
- **Changing somebody else's device** or deleting the sign-in needs a second kind of code, or the phone that bought it.
- **Refunds** come from Apple (App Store Server Notifications, version 2, to `/v1/apple`).
- **Kept:** email address, addresses of people a buyer added (until removed, or either sign-in is deleted), purchase number, device names with the days they were added and last used. Codes, sign-in keys and network addresses only as hashes. Never what anybody watches.
- **For the stores' reviewers:** `review@sofalark.com` signs in with the fixed code in the secret `REVIEW_CODE` (6 digits, only the owner knows it) and has Pro. No email goes there. The five phones used last keep their places. To shut it: change or remove the secret and deploy.
- **For testers** before the app is in the store: `testers@sofalark.com` with the secret `TEST_CODE`. Every phone gets its own account with Pro (40 at most), until `TEST_UNTIL` in `wrangler.toml`. After that Pro goes off there and the accounts are deleted.
- Limits: 5 codes an hour per address, 20 an hour per network, 20 a day per network, 95 a day in all, of which 57 for addresses without an account (Resend's free plan stops at 100). Only emails really sent count towards the 95.

`npm install && npm test` runs everything on this computer in Cloudflare's own engine, with a made-up Apple.
`node test/serve.js` starts it for the app's tests (`ACCOUNT_TEST=1 swift test`).
Changing the `SERVER` file tests it and puts it on Cloudflare (new files in `migrations/` first).

Known gaps, accepted: an iPhone with the buyer's App Store account but another iCloud account keeps its own list until it signs in.
