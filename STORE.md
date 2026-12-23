# App Store Connect

- **Name:** Sofalark. **Subtitle:** Player for your own sources. **Bundle ID:** `com.sofalark.app`. **SKU:** `sofalark-iphone`.
- **Category:** Photo & Video (second: Entertainment). **Price:** free.
- **In-app purchase:** non-consumable `com.sofalark.app.pro`, "Sofalark Pro", CA$29.99 with Canada as the base country, other countries follow from that (owner, 2026-12-22), family sharing OFF. Works on up to 5 of the buyer's devices at a time; the list is in the buyer's own iCloud, managed under Settings > Pro.
- **Keywords:** m3u,playlist,player,mkv,video,tv guide,airplay,epg,media
- **App privacy:** Data Not Collected. **Encryption:** only what iOS has built in.
- **Age rating:** answer that the app gives access to content users add themselves.

## Description
Sofalark plays the channels and videos you already have.

Add an M3U playlist or sign in to your media service, and Sofalark turns it into tidy shelves: live channels with what's on now, movies and series with posters, and one search for everything.

- Carries on where you left off, and goes on to the next episode
- Plays .mkv as well as .mp4, without converting
- Sends films to your TV with AirPlay while you keep browsing
- No account, no ads, no tracking

Sofalark Pro, bought once and usable on up to 5 of your devices at a time: more than one source, the whole TV guide, a small window over other apps, and groups locked with a code.

Sofalark comes with no channels, playlists or subscriptions. Only add sources you have the right to watch.

The films in the pictures are Big Buck Bunny, Sintel, Tears of Steel and Elephants Dream by the Blender Foundation (blender.org), shared under the Creative Commons Attribution licence.

## Notes for the reviewer
Sofalark is a player for sources people add themselves, like a podcast or RSS app for video. It contains no channels and we offer none.
To try it, tap "Try it with free films" on the first screen: four open films by the Blender Foundation (Creative Commons Attribution) and Apple's own HLS sample stream. No login is needed.
The app allows http because people add their own servers, many of them at home, without https.
When a viewer's own source names its groups after a platform (for example "Netflix"), the app gathers those groups into one shelf with that name. The names come from the viewer's source; the app adds no content, logos or links.
Pro is a non-consumable. It works on up to 5 of the buyer's devices at a time, which the purchase screen says before buying. Settings > Pro lists the devices and frees a place for a new one, any time and without contacting us.
It listens on the phone itself (127.0.0.1) to hand repackaged .mkv films to AVPlayer, and on the Wi-Fi only while such a film plays over AirPlay.

## Before sending it in
- Platform shelves (Netflix, Disney+ ...) are put together on the phone from the source's own group names (`Platforms.swift`): plain names, no logos, no outside data. Say so in the reviewer notes. Later: Wikidata (free for any use) for who a title was made for; TMDB's lists need a commercial agreement.
- Pictures (Apple's rules: developer.apple.com/app-store/asset-best-practices): `brand/store/`. Header 3840x1646 and search 3840x2560, order of the screenshots 2, 3, 1, 5. Number 4 stays out while the app says "Xtream Codes compatible" on that screen: Apple wants no references to other platforms.
- "Xtream Codes" is out of the app's texts (owner agreed 2026-12-22), goes out with build 3. Build 2 still says it: don't send build 2 in. Screenshot 4 needs a new picture after that.
- Decided 2026-12-22: launch on iPhone as it is, without accounts. One Pro for iPhone and Android together (email sign-in, own server, `Seats` list moved there) comes with the Android app. Until then the store text and website don't mention Android.
- [ ] App ID: iCloud capability on (key-value storage), needed for the device list.
- Terms: keep Apple's standard ones at launch. Own terms must still allow any Apple device the buyer owns (Apple's minimum terms, point 2), so they wouldn't settle the 5-device limit, and they must show the seller's address, phone and email. The limit is said in the description, on the purchase screen and to the reviewer instead. Look at this again once a company is registered.
- Seller at launch: the owner as an individual (their legal name). Later: a registered company, then ask Apple to change the membership to an organization.
- Countries: all except the 27 EU countries at launch (owner, 2026-12-22). Sellers there have to show a contact address, phone and email in the store. The UK, Norway and Switzerland aren't in the EU.
- Seller name on the website: Owen Houle (added 2026-12-22). Has to match the Apple developer account.
- [ ] sofalark.com (or another page) online with privacy and support; `Links` in `App/Sources/Views/SettingsView.swift` fits it
- [ ] Trademark check (CIPO, USPTO) and the name reserved here
- [ ] The free-film links answer (the `DEMO` lines of the Mac test)
- [ ] Tried on a real iPhone, with AirPlay to a real TV
- [ ] Paid Apps agreement, tax and bank details filled in by the owner, or Pro can't be sold
- [ ] Answer every question of the reviewer truthfully, also about who owns the business
