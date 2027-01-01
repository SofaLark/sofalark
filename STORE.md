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
- Shows the text subtitles inside .mkv films
- Sends films and live channels to your TV with AirPlay while you keep browsing
- No account, no ads, no tracking

Free: live channels, plus two movies and three episodes to try.

Sofalark Pro, bought once and usable on up to 5 of your devices at a time: every movie and series, more than one source, the whole TV guide, a small window over other apps, and groups locked with a code.

Sofalark comes with no channels, playlists or subscriptions. Only add sources you have the right to watch.

The films in the pictures are Big Buck Bunny, Sintel, Tears of Steel and Elephants Dream by the Blender Foundation (blender.org), shared under the Creative Commons Attribution licence.

## Notes for the reviewer
Sofalark is a player for sources people add themselves, like a podcast or RSS app for video. The app contains no channels, playlists or subscriptions, and sells none.
To try it, tap "Try it with free films" on the first screen: four open films by the Blender Foundation (Creative Commons Attribution) and Apple's own HLS sample stream. No login is needed.
The app allows http because people add their own servers, many of them at home, without https.
Movies and series in the viewer's own source are also shown sorted by the platform they were made for (for example "Netflix"). This comes from the source's own group names and from a list of facts from Wikidata inside the app. It is a way of sorting only: the app isn't affiliated with these platforms, shows no logos, and adds no content or links to them.
Pro is a non-consumable. It works on up to 5 of the buyer's devices at a time, which the purchase screen says before buying. Settings > Pro lists the devices and frees a place for a new one, any time and without contacting us.
It listens on the phone itself (127.0.0.1) to hand repackaged .mkv films to AVPlayer, and on the Wi-Fi only while such a film or a live channel plays over AirPlay (the phone fetches the channel and hands it to the TV).

## Version 1.1 (branch `dts-sound`, on top of `accounts`)
1.0.0 (build 5) was approved on 2026-12-25. 1.1.0 (build 6) went to TestFlight on 2026-12-25, 14:25 UTC: films, live, buying and platforms passed on the simulated iPhone; not yet tried on a real one.
- **DTS, Opus, MP3, MP2 and PCM sound in .mkv films** become Dolby Digital in the app. Our own decoder, from the public standard, without a licence from DTS. The owner was told on 2026-12-25 that the core patents have probably run out but nobody with a law degree has confirmed it, that the DTS-HD layer is left out on purpose, and that DTS has made player apps drop it before; he decided to put it in. Don't write "DTS" in the store texts or pictures, and never use the logo. To leave it out: `NO_DTS` in `Package.swift`, then a new build.
- "What's New": More .mkv films play with sound.
- **Platform list** renews itself every week from sofalark.com. Privacy page already says so.
- **Casting picture** third (`Sofalark-63-6.png`), and in the description "Sends films and live channels to your TV with AirPlay while you keep browsing".
- The sign-in stays invisible while `SignIn.address` is empty, so 1.1 can go out before it.

## Version 1.2 (branch `subtitles`, on top of 1.1)
1.2.0 (build 7) went to TestFlight on 2026-12-25, 19:43 UTC, and takes the place of 1.1, which was never sent in: its notes below apply too. Films, sound, subtitles, live, buying and the free limit passed on the simulated iPhone; not yet tried on a real one or a TV.
- **Subtitles inside .mkv films** (SRT, ASS/SSA, WebVTT), under the player's own subtitle button, also over AirPlay. Not shown: subtitles that are pictures (Blu-ray, DVD).
- "What's New": Subtitles inside .mkv films. Pick them with the subtitle button in the player; your choice stays for the next episode.
- Don't promise "all subtitles" in the description.
- **Movies and series need Pro after 2 movies and 3 episodes** (owner, 2026-12-25). Live channels and the films that come with the app stay free. The numbers are in `FreeTitles.swift`. A title counts after 3 minutes (or half of something short), can be finished and seen again, and the count survives deleting the app (Keychain, codes instead of names, nothing leaves the phone, so "Data Not Collected" stays true). People who already have the app get their 2 and 3 with the update.
- **To change together with sending it in:** the description's last paragraph on Pro becomes: "Free: live channels, plus two movies and three episodes to try. Sofalark Pro, bought once and usable on up to 5 of your devices at a time: every movie and series, more than one source, the whole TV guide, a small window over other apps, and groups locked with a code." The in-app purchase's own description in App Store Connect: "Every movie and series, more sources, full guide" (at most 45 characters: "All movies and series, more sources"). Website: branch `free-titles` of SofaLark/website.
- "What's New", added: Movies and series are now part of Sofalark Pro, with two movies and three episodes free to try. Live channels stay free.
- **For the reviewer, added:** Without Pro, the app plays live channels without limit, and two movies and three episodes from the viewer's own source; the free films that come with the app are never limited. Pro is the same one-time In-App Purchase as before. It unlocks the player, not content: the app sells and provides no films.

## Version 1.2.1 (branch `cast-button`)
A tester with 1.2 (2026-12-27) had no cast button in the player. The button is Apple's and, going by another developer's report, goes away while `allowsExternalPlayback` is off, which it is for .mkv films and live channels until a TV is chosen. Not proven to be his case. The player now has its own button (`PlayerController`), shown whenever Apple's may be missing. Seen in the simulator on a live channel; choosing a TV with it needs a real phone.
- "What's New": A cast button that is always there while you watch.

## With the sign-in update (branch `accounts`, first update after launch; owner agreed 2026-12-25)
The buyer signs in with their email on any phone; each phone takes one of the five places. Family Sharing stays OFF: it would give every relative five places and can't be undone. Off in the app until `SignIn.address` in `App/Sources/Pro.swift` is filled in.
Order: Cloudflare and Resend accounts, the three secrets, `SERVER` changed (deploys), `SignIn.address` filled in, `MACTEST`, `TESTFLIGHT`, tried on two real phones; then together with sending it in:
- **App privacy:** no longer "Data Not Collected". Collected, linked to the person, not for tracking, only for "App Functionality": Email Address, Purchase History, Device ID, Other Data (device name). Say "optional" where Apple asks; it is only collected from people who sign in.
- **App Store Connect > App Information > App Store Server Notifications:** production and sandbox address `<server>/v1/apple`, version 2. Without it refunds aren't noticed.
- **Website:** publish the branch `sign-in` of SofaLark/website (privacy, support).
- **Description:** "No account, no ads, no tracking" becomes "No account needed, no ads, no tracking"; "usable on up to 5 of your devices at a time" becomes "usable on up to 5 devices at a time". **Screenshot 4** says "No account with us": becomes "No account needed".
- **For the reviewer, added:** Signing in is optional: buying and using Pro on the buyer's own devices works without it. With their email the buyer can use the same five places on phones that have another Apple Account, their own or someone's they choose, and later on Android. The email code only proves who is signing in; Pro itself is sold only through In-App Purchase, and the server accepts only a purchase signed by the App Store. Settings > Pro > Delete this sign-in deletes the account.
- The reviewer needs a way in: no demo account needed, any email address works, and a Sandbox purchase counts.
- Risk: guideline 3.1.1 forbids "own mechanisms to unlock" and 3.1.3(b) only speaks of the buyer's own use on other platforms. If Apple objects, the update waits, not the app that is out.

### State on 2026-12-27
1.3.0 (build 9, branch `sign-in-live`: 1.2.1 plus sign-in switched on) and 1.2.1 (build 8, cast button only) are on TestFlight. Server: https://sofalark-accounts.owenhouligan.workers.dev (notices from Apple to `/v1/apple`). Privacy page is published; support, `updates` and `iptv-player` follow when 1.3 is out ("five of your devices" becomes "five devices"; the support answer is in the website's branch `sign-in`). Passed in the simulator: sign-in against a local server, cast button, 10-bit HEVC. Not tried: a real email code, two real phones, a real TV. If Apple objects to the sign-in, send in 1.2.1 instead.
- "What's New" 1.3: A cast button that is always there while you watch. New, and optional: sign in with your email to use your Sofalark Pro on phones with another Apple Account. Each phone takes one of your five places.

### Version 1.4.0 (2026-12-28; Apple says 1.3.0 is approved, so it could not go into that one)
Guide with all channels side by side (Pro), .mkv films without an index, refresh button, buffer size, backup server, groups to hide and sorted by country, channel names kept current in groups without a guide, whole schedules, English sound first (can be changed), next/previous/last channel and next episode in the player, TVs without AirPlay (DLNA). Tried in the simulator with a made-up TV and server; not on a real iPhone or TV.
- "What's New": The TV guide now shows all channels side by side. Send movies and channels to many TVs without AirPlay. Next and previous channel in the player, a backup server, a buffer setting, and a way to hide groups you don't need.
- The description's Pro paragraph may say "the whole TV guide, all channels side by side".
- **Sharing by email** (owner's wish, 2026-12-28): the buyer adds a person's email, that person signs in with their own email and code. Five devices in all. The server has to be deployed before the app goes to TestFlight or Google Play.
- "What's New", added: Share Sofalark Pro with family: add their email, and they sign in with their own. Pro works on five devices in total.
- **App privacy:** nothing new to tick: Email Address (also of people the buyer adds), Purchase History, Device ID, Other Data; linked, not for tracking, App Functionality. Google's Data safety: the same.
- **For the reviewer:** Signing in is optional. The buyer can add the email addresses of people they share with; those sign in with their own email. Five devices in all. Pro is sold only through In-App Purchase, and the server accepts only a purchase signed by the App Store.
- **Website:** branch `sharing` of SofaLark/website: first commit (privacy, delete) with the server, second (help, what's new) when 1.4 is out. It replaces the branch `sign-in`.

## Version 1.4.1 (branch `sign-in-live`)
A client (2026-12-29): AirPlay works, the app's own list finds no TV. Not proven which of these it is: the first search ended before "Allow" was chosen for the local network; the TV doesn't answer a question sent to it alone (the usual call to the whole Wi-Fi needs Apple's permission `com.apple.developer.networking.multicast`, to be asked for); a VPN. Now: waits for "Allow" and says when it's missing, looks where Samsung (9197) and Sony (52323) describe themselves, remembers TVs, takes a typed address, shows details. A TV that refuses the service's address gets the film through the phone (`FilmPass`, channels `LiveRelay`); the app then has to stay open.
- **Guide** (owner's wish, 2026-12-29): channels without a guide are asked for one after the other while the guide is open (`AppModel.fill`), an empty answer is asked again after 30 minutes, the guide is fetched again after 2 hours, or after 30 minutes when most of it ends within 12 hours; over mobile data after 12 hours as before.
- "What's New": Casting finds more TVs without AirPlay, tells you what to do when it finds none, and plays on TVs that used to refuse a movie. The TV guide fills in more channels and stays up to date.
- The player's own buttons (cast, next channel) stayed away when the screen was touched in the first seconds of a channel: they now come with Apple's.

## Version 1.4.2 (branch `sign-in-live`)
1.4.1 (build 14) went to Apple on 2026-12-29. A client: something new could only be sent to the TV after closing the app. Cause: the old film wasn't stopped first; a TV that refuses then went on with it while the app had let go of it. Now what is on the TV stops first.
- "What's New": Choosing something else while you cast now swaps it on your TV right away. Movies keep more ready, recover faster when the connection drops, and load ahead first when a server is slow.
- Report of the same day, "movies freeze every 30 seconds": measured with the test account in the evening (GitHub's machine, US). The service spreads its films over several servers, a film always comes from the same one, and reconnecting changes nothing: 100 to 280 Mbit/s on one, 3 to 5 on another (films need 3 to 13), next to nothing on a third. Also: 3 of 6 films lost their connection once within 200 s; back in 2 s. `HttpSource` only notices that when what it has is used up: now the next connection is opened at once, twice as much is kept ready, and the viewer is told when a film comes in too slowly. 509 means that too many connections of the account are in use.

## Deadline: April 2027, build with Xcode 27
Apple (ITMS-90725, first seen with build 1, 2026-12-22): from April 2027 uploads have to be built with the iOS 27 SDK (Xcode 27). Builds uploaded before that stay in the store and on TestFlight; only new uploads are refused.
To do, by the end of February 2027: in `testflight.yml` and `test.yml` change `runs-on: macos-15-intel` to `xcode-27` (GitHub's image, Apple silicon only). Then test everything again on iOS 27: how the app looks, playback, AirPlay, the small window. Check that `ffmpeg` and XcodeGen still install and that the newest Xcode picked there isn't a beta (Apple takes no beta builds).

## Before sending it in
- Platform shelves (Netflix, Disney+ ...): from the source's own group names, and from a list of what each platform made. Since 1.1 the list renews itself: SofaLark/website makes `platforms.tsv` every Monday from Wikidata (CC0, free for any use) plus about 100 titles by hand (`tools/` there), and the app fetches it about once a week. `App/Resources/platforms.tsv` is what a new phone starts with: copy the newest one over it before a release. Plain names, no logos. TMDB's own lists would need a commercial agreement; a feed of what is streaming right now (Streaming Availability API, from US$49 a month) was put off by the owner on 2026-12-25.
- Casting picture made 2026-12-25 (`Sofalark-63-6.png`), true for build 5: place it third. `...-4-after-sign-in.png` replaces picture 4 with the sign-in update.
- Pictures (Apple's rules: developer.apple.com/app-store/asset-best-practices): `brand/store/`. Header 3840x1646 and search 3840x2560, order of the screenshots 2, 3, 1, 4, 5.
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

## Version 1.4.3 (branch `sign-in-live`)

On the App Store since 2026-12-31 (build 17); the website has it. Before that, since 2026-12-30: 1.4.1 (build 14). 1.4.2 never went out, so this version brings its changes too.

What's New: "Search by actor: type a name to see the movies and series in your source that they are in."

Where the names come from: the source's own list (series), and `people/<two letters>.tsv` on the website, made every week from Wikidata (CC0) by `tools/people.py` there, matched by TMDB number. The app asks for the first two letters of a typed word only; the privacy page says so. The list has to be on the website before this version is out.

## Version 1.4.4 (branch `sign-in-live`)

Clients (2026-12-31): channels are heard while the guide stays on the screen, now and then, until the app is closed. Cause: "Watch" on a show's page in the guide waited half a second for that page to close; when that took longer, iOS dropped the player's screen without an error, and the app then took it for open. Now it is tried until it is there (`Playback.bring`), and a player without a screen no longer blocks the next one.
- "What's New": Fixes channels from the TV guide that played with sound only and no picture.
- Found on the way, not in this version: about 2 of 48 channels of the test account are H.265 in MPEG-TS, which Apple's player plays without a picture. Branch `live-hevc` has the repackaging (`tshls.c`), not connected yet.

## Version 1.5.0 (branch `sign-in-live`): additional screens

The owner's wish (2027-01-01): more than 5 devices. CA$5 for each extra screen, paid once and kept, at most 10 in all for now (`MOST` in `server/src/app.js`; raising it there is enough, the apps offer what the server says).

- The screens belong to the email, so a sign-in is needed, and they work on every kind of device. Only the buyer can add them.
- App Store: one consumable, `com.sofalark.app.screen`, bought with a quantity. Google Play: `screens_1` … `screens_5`. Amazon: consumables `sofalark_screens_1` … `sofalark_screens_5`. Google and Amazon don't let the app say how many, so each number is a product there.
- The store hears "delivered" only after the server has the screens. Until then the purchase comes back at every start.
- The server goes first (SERVER), then the apps. The products have to exist and be approved before the apps go out.
- "What's New": Need more than 5 devices? Add extra screens to Sofalark Pro in Settings. Pay once for each and keep them.
- For the reviewer: Settings > Add additional screens, after signing in with the review address. Extra screens let Pro run on more devices at a time; they are kept with the account on our server, because a consumable can't be restored by the App Store.
