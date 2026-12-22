# App Store Connect

- **Name:** Sofalark. **Subtitle:** Player for your own sources. **Bundle ID:** `com.sofalark.app`. **SKU:** `sofalark-iphone`.
- **Category:** Photo & Video (second: Entertainment). **Price:** free.
- **In-app purchase:** non-consumable `com.sofalark.app.pro`, "Sofalark Pro", family sharing on. Suggested price US$9.99 (owner decides).
- **Keywords:** m3u,playlist,player,mkv,xtream,video,tv guide,airplay,epg,media
- **App privacy:** Data Not Collected. **Encryption:** only what iOS has built in.
- **Age rating:** answer that the app gives access to content users add themselves.

## Description
Sofalark plays the channels and videos you already have.

Add an M3U playlist or sign in to your media service, and Sofalark turns it into tidy shelves: live channels with what's on now, movies and series with posters, and one search for everything.

- Carries on where you left off, and goes on to the next episode
- Plays .mkv as well as .mp4, without converting
- Sends films to your TV with AirPlay while you keep browsing
- No account, no ads, no tracking

Sofalark Pro, bought once: more than one source, the whole TV guide, a small window over other apps, and groups locked with a code.

Sofalark comes with no channels, playlists or subscriptions. Only add sources you have the right to watch.

## Notes for the reviewer
Sofalark is a player for sources people add themselves, like a podcast or RSS app for video. It contains no channels and we offer none.
To try it, tap "Try it with free films" on the first screen: four open films by the Blender Foundation (Creative Commons Attribution) and Apple's own HLS sample stream. No login is needed.
The app allows http because people add their own servers, many of them at home, without https.
It listens on the phone itself (127.0.0.1) to hand repackaged .mkv films to AVPlayer, and on the Wi-Fi only while such a film plays over AirPlay.

## Before sending it in
- Seller at launch: the owner as an individual (their legal name). Later: a registered company, then ask Apple to change the membership to an organization.
- [ ] Countries: decide about the EU. Sellers there have to show a contact address, phone and email in the store.
- [ ] sofalark.com (or another page) online with privacy and support; `Links` in `App/Sources/Views/SettingsView.swift` fits it
- [ ] Trademark check (CIPO, USPTO) and the name reserved here
- [ ] The free-film links answer (the `DEMO` lines of the Mac test)
- [ ] Tried on a real iPhone, with AirPlay to a real TV
- [ ] Paid Apps agreement, tax and bank details filled in by the owner, or Pro can't be sold
- [ ] Answer every question of the reviewer truthfully, also about who owns the business
