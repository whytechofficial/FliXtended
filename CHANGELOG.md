# FliXtended Changelog

## v4.5.0 (2026-12-27)

- Nalanda is back — HD quality with multi-audio dubs working again.
- Kanchipuram unlocked — up to 1080p+ with Hindi, Tamil, Telugu, Malayalam and Kannada audio.
- Somnath — 1080p multi-audio for Indian titles.
- Hampi audio fixed — every language plays, and switching works.
- Audio switching fixed across providers — pick your language mid-movie.
- Travancore fixed — old classics play again with correct release-year and language matching.
- New Surprise Me button — tap the dice, discover something new.
- Smarter recommendations — your language first, then era, genre and cast.
- Cleaner home header and smoother playback.
- Copyable diagnostics on all providers and Live TV channels — copy the diagnostic from the player and send it to us, fixing gets faster.
- TMDB, supercharged: posters and details now load direct from TMDB first — direct api.themoviedb.org, then direct api.tmdb.org with a second key — and only fall back to the jiofix and jiofix2 workers when direct is blocked, so Jio users stop hitting the daily worker outage.
- Deno is gone: the Deno proxy layer is removed from the chain entirely, cleaner and faster under the hood.

## v4.4.3-beta143 (2026-12-02)

- Travancore plays the best copy now: when several uploads of the same film exist in one language, the app tries the top ones and plays the highest-quality copy — a remastered 1080p/4K upload beats the old 360p one, even if the 360p one ranked first. It reads each upload's real quality ladder (a manifest alone proves nothing — a 360p upload has one too) and stops once it has 1080p or better.
- Travancore quality, second try (from beta142, unshipped): the Vettam uploads handed neither mobile client a manifest at all, so the quality stayed locked at 360p — the provider now asks the WEB client too for the manifest, and also takes the 720p MP4 the WEB response sometimes lists.
- Travancore languages, steadier: Tamil vanished from the Audio menu for one run because its top uploads failed to resolve and the group was dropped after 2 tries — it now gets 4 tries, and a dropped language is logged so it can be traced.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.3-beta142 (2026-12-02)

- Travancore quality, second try: beta141's DASH fix did nothing on-device — the Vettam uploads handed neither mobile client a manifest at all, so the quality stayed locked at 360p. The provider now asks the WEB client too (a third chance at the manifest) and also takes the 720p MP4 the WEB response sometimes lists — the Quality sheet should finally show more than 360p.
- Travancore languages, steadier: Tamil vanished from the Audio menu for one run because its top uploads failed to resolve and the group was dropped after 2 tries — it now gets 4 tries, and a dropped language is logged so it can be traced.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.3-beta141 (2026-12-02)

- Travancore quality, fixed properly: the app used to read only YouTube's ready-made MP4 files (360p, sometimes 720p) and miss everything above — the 720p/1080p/2160p ladder lives in YouTube's adaptive streams, so the provider now takes the DASH manifest (HLS as fallback) as the Adaptive entry and the player offers the full ladder, just like YouTube's own menu.
- Travancore layout, Karamara-style: the Audio button now shows whenever a film has language versions to pick from (it was hidden because each YouTube file carries a single audio track), and the Quality sheet now lists only the playing language's qualities — pick the language in Audio, pick its quality in Quality.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.3-beta140 (2026-12-02)

- Travancore (YouTube) now finds every language version of a film: play Vettam and the player's Sound menu lists Malayalam, Hindi, Tamil and the rest it finds, one file per language, original first — switching keeps your place. The quality menu is real now too: every quality YouTube offers (usually 360p, sometimes 720p) plus an Adaptive entry, instead of Auto-only.
- TMDB is now direct-first (from beta139): the app tries direct TMDB before any worker, so Airtel, Vi, BSNL and Wi-Fi users never touch a worker at all — only Jio users (direct blocked) fall through to the Cloudflare workers, then Deno. Both workers and Deno were exhausted before midnight on 1 Dec, so this should stop the daily evening outage. Fail-safe stays: each route is probed with a 4-second timeout, and the working route is cached for 5 minutes.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.3-beta139 (2026-12-01)

- TMDB is now direct-first: the app tries direct TMDB before any worker, so Airtel, Vi, BSNL and Wi-Fi users never touch a worker at all — only Jio users (direct blocked) fall through to the Cloudflare workers, then Deno. Both workers and Deno were exhausted before midnight on 1 Dec, so this should stop the daily evening outage. Fail-safe stays: each route is probed with a 4-second timeout, and the working route is cached for 5 minutes.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.3 (2026-12-01)

### 🎄 Christmas hat, fixed

- The Santa hat on the Home header F logo now sits on the F like a cap it is wearing — the whole F and the whole top bar stay visible underneath. It took three tries: beta135 floated on the circle, beta136 covered most of the F (it aimed at a 26 dp mark that doesn't exist on screen — the real mark is 21 dp), and beta137 finally perched the trim on the bar's top edge with nothing touching the F.

### 📺 TV launch crash, fixed

- 32-bit (armeabi-v7a) support is back, so the app opens on 32-bit TVs like the Firestick 4K Max gen2 again. 4.4.2.2 dropped it to stay under 100 MB and those TVs installed it, then flashed back to the launcher. Beta134 proved the cause: the same build with 32-bit back in opened fine on the Firestick.

### 📦 Smaller stable build

- The stable build no longer ships the Intel (x86_64) code — that is only for PC emulators, and no real phone or TV needs it. The stable is ARM only now (64-bit + 32-bit), so it stays under 100 MB with 32-bit back in. Beta builds keep all three, so they can still be tested on PC emulators.

## v4.4.2-beta137 (2026-12-01)

- The Santa hat on the Home header F logo is perched on the F's top bar like a worn cap — the whole F and the whole top bar stay visible underneath. Beta136 put the trim on the bar's centreline and covered most of the F; this time the trim's lower edge rests on the bar's top edge, measured from the real 21 dp mark (beta136 aimed at a 26 dp mark that doesn't exist on screen). Hat is smaller again (22 dp).
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.2-beta136 (2026-12-01)

- The Santa hat on the Home header F logo is resized and seated again, this time measured from the actual artwork: the hat's mouth (the fur trim) is now exactly as long as the F's top bar and lies along it, so the top bar wears the hat. Beta135 was still floating on the circle — the trim sat above the bar, not on it.
- 32-bit (armeabi-v7a) support stays in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2.

## v4.4.2-beta135 (2026-12-01)

- The Santa hat on the Home header F logo is repositioned to sit on the F: smaller (34 dp, down from 46), shifted down and right, so the fur trim rests on the F's top bar and the pompom stays inside the circle instead of hanging off its left edge.
- 32-bit (armeabi-v7a) support is back in this build — the fat APK again, so it opens on 32-bit TVs like the Firestick 4K Max gen2. Beta134 proved the TV launch crash was the 32-bit drop: it opened fine on the Firestick where 4.4.2.2 would not.

## v4.4.2.2 (2026-11-29)

This release fixes playback: every movie and episode failed to start because the app's history database refused to open — that is fixed, and Play works again. The big catch-up — beta92 to beta129: the Material 3 redesign, live sports, new sources for old films, the Christmas hat, and a cleanup of the sources that didn't work. Plus two fixes on top: movie data keeps working when the main service is down, and Kaveri's quality list works on every sports server. This release fixes the update screen: it used to collapse into one giant download button with nothing else on it — the version card, the required notice and the what's-new list are back, and the Download button is a proper glass pill at the bottom.

### 🔁 Movie data keeps working when the main service is down

- The app now has a backup route for its movie data. When the main service hits its daily limit, the app switches to a backup on its own — posters included — instead of Home failing with "Something went wrong". The backup is checked automatically, and when the main service is back, the app goes back to it.

### 🎄 Christmas

- The F logo on the Home screen wears a Santa hat while the Christmas theme is live (Dec 1–27). The launcher icon is untouched — the hat is in-app only, and it comes off by itself after Dec 27.

### 🎬 New ways to find films

- Travancore is here — old films from YouTube, inside the app. The old Malayalam films that were missing, like Kireedam, now play from official channels first. Full films from other channels count too if they pass the checks; clips, trailers and narrated story videos are kept out — a video has to be close to the film's length to count.
- Travancore plays first try now — Kireedam confirmed on the phone.
- Madurai joined for Asian dramas.
- Dwaraka, Ujjain and Thanjavur were tried in the betas and are gone in the final — they didn't work on Jio and aren't needed. Travancore and Madurai are the new sources that stay.

### 📡 Live TV

- Kaveri is a fourth live TV source — live sports. An Events screen shows today's matches, plus 99 sports channels.
- Kaveri actually plays now: the fix for its encryption means 17 of 28 channels played in testing, and a live ISL match streamed cleanly. Some channels still fail — dead links on their side, or ones that never finish loading.
- Kaveri's quality list now shows every quality the stream offers (240p to 1080p), like the LivXow app does — on the HLS servers and on the HD DASH servers alike. Before, it only showed Auto — now you can pick one yourself.
- Work on making live channels start faster ran through beta99–104, but they still don't start any faster in testing — that one's still open.
- Sony Pal still can't play — its format needs a decoder this phone doesn't have.

### 🎨 Material 3 redesign

- The whole app moved to Material 3: flat solid surfaces first, with glass kept only where it was circled — the hero Play button and the details chips — and the player keeps its own look.
- One gold everywhere now: the deep title gold (#D89838), solid, in both themes — so gold looks gold every day, on every screen.
- The bottom bar is rebuilt on the MidoriSU model: the selected tab is a solid gold capsule holding icon + label, the rest are bare icons. The capsule no longer gets cut off at the ends, the bar itself is solid (nothing shows through it), and tab switches use the Material 3 Expressive spring — the pill stretches toward the new tab and settles with a bounce.
- Tab switches slide now, and the splash F stays gold always.
- Headers are transparent floating bands everywhere: a glass circle on the left, a centre title pill, an action circle on the right. The Home header is rebuilt on that model — F logo in a circle, FLIXTENDED pill, downloads circle.
- The player lost its blur completely, and the slab behind the controls is gone. Fullscreen controls sit in one long pill bar again, and the portrait player chips are visible pills.
- Discover and New & Hot headers settled: only the Discover heading pill floats while the rail scrolls away, the heading pill shrinks when you pick a filter (with Clear All on the right), and New & Hot titles are visible again in light mode. Selected segments no longer go dark in light mode.
- The login screen's wordmark is gold, the logo lost its white tile, and Sign out is a bright red solid button when glass is off.
- Viewing Insights tabs follow the bottom-nav model.

### 🪟 Glass, settled

- The glare saga is over: after four rounds of moving the light around, every painted highlight is gone. Glass now comes only from the translucent fill, the blur of what's behind it, a faint hairline and a soft shadow — the Instagram and Telegram model.
- Blur lives on pills only, and it's light — the player never blurs, and nothing blurs over moving video.
- Pills got their frosted blur back, on by default; turning Glassmorphism off gives you flat Material 3. Selected pills get the frosted treatment too.
- The blur was lightened once more after it felt heavy on the home screen.

### 📺 Continue Watching, finished properly

- Finishing a title used to break after the first one — only the first finished title ever stuck. That's fixed at the root: finished titles record properly now.
- A title with missing artwork used to vanish from your history instead of recording. It records now.
- There's a separate Watched row under Continue Watching, on Home and in My Flix, so finished titles have their own place.

### ⬇️ Downloads

- Downloads keep going in the background and resume themselves after a network drop. "Save a copy" is faster for single-file downloads, and if a download is waiting on the network it says so instead of looking stuck.

### 📱 Tablets

- On tablets in landscape, the watch page is two-pane now: video on the left, episodes and details beside it — no more forced fullscreen when you rotate.

### ❄️ Seasonal

- Snow falls with wind and depth now — near flakes drift more than far ones — and snow caps sit on the nav pill, the hero buttons and a few other surfaces while Christmas is live.

### 🔒 Privacy

- Anonymous usage statistics: the app counts how many people use it and which screens they open — nothing else. No watch history, no searches, no titles. You can turn it all off in Settings → Privacy.

### 🐛 Fixed

- Play works again: every movie and episode failed to start because the app's history database refused to open. The database upgrade now skips steps that are already done, so the history opens and playback starts.
- A rare crash on the splash screen is fixed.
- The update screen is fixed: it used to show only one giant download button and nothing else. The version card, the required notice and the what's-new list are back, and the Download button is a proper glass pill at the bottom.
- The home screen no longer waits on a network check before showing your content — it loads straight away.
- The Live TV header is fixed: the back arrow sits centred in its circle, and the refresh button has room to breathe.
- Player controls no longer stick white after a tap — they stay glass, and the tap works the first time.
- The Watchlist button on the hero is readable again in light mode with glass off.
- The dark strip at the top of the screen in light mode is gone.
- If a channel has picture trouble, the app now says "Channel unavailable" instead of sitting on a black screen with sound.

## v4.4.2.1 (2026-11-29)

The big catch-up — beta92 to beta129: the Material 3 redesign, live sports, new sources for old films, the Christmas hat, and a cleanup of the sources that didn't work. Plus two fixes on top: movie data keeps working when the main service is down, and Kaveri's quality list works on every sports server. This release fixes the update screen: it used to collapse into one giant download button with nothing else on it — the version card, the required notice and the what's-new list are back, and the Download button is a proper glass pill at the bottom.

### 🔁 Movie data keeps working when the main service is down

- The app now has a backup route for its movie data. When the main service hits its daily limit, the app switches to a backup on its own — posters included — instead of Home failing with "Something went wrong". The backup is checked automatically, and when the main service is back, the app goes back to it.

### 🎄 Christmas

- The F logo on the Home screen wears a Santa hat while the Christmas theme is live (Dec 1–27). The launcher icon is untouched — the hat is in-app only, and it comes off by itself after Dec 27.

### 🎬 New ways to find films

- Travancore is here — old films from YouTube, inside the app. The old Malayalam films that were missing, like Kireedam, now play from official channels first. Full films from other channels count too if they pass the checks; clips, trailers and narrated story videos are kept out — a video has to be close to the film's length to count.
- Travancore plays first try now — Kireedam confirmed on the phone.
- Madurai joined for Asian dramas.
- Dwaraka, Ujjain and Thanjavur were tried in the betas and are gone in the final — they didn't work on Jio and aren't needed. Travancore and Madurai are the new sources that stay.

### 📡 Live TV

- Kaveri is a fourth live TV source — live sports. An Events screen shows today's matches, plus 99 sports channels.
- Kaveri actually plays now: the fix for its encryption means 17 of 28 channels played in testing, and a live ISL match streamed cleanly. Some channels still fail — dead links on their side, or ones that never finish loading.
- Kaveri's quality list now shows every quality the stream offers (240p to 1080p), like the LivXow app does — on the HLS servers and on the HD DASH servers alike. Before, it only showed Auto — now you can pick one yourself.
- Work on making live channels start faster ran through beta99–104, but they still don't start any faster in testing — that one's still open.
- Sony Pal still can't play — its format needs a decoder this phone doesn't have.

### 🎨 Material 3 redesign

- The whole app moved to Material 3: flat solid surfaces first, with glass kept only where it was circled — the hero Play button and the details chips — and the player keeps its own look.
- One gold everywhere now: the deep title gold (#D89838), solid, in both themes — so gold looks gold every day, on every screen.
- The bottom bar is rebuilt on the MidoriSU model: the selected tab is a solid gold capsule holding icon + label, the rest are bare icons. The capsule no longer gets cut off at the ends, the bar itself is solid (nothing shows through it), and tab switches use the Material 3 Expressive spring — the pill stretches toward the new tab and settles with a bounce.
- Tab switches slide now, and the splash F stays gold always.
- Headers are transparent floating bands everywhere: a glass circle on the left, a centre title pill, an action circle on the right. The Home header is rebuilt on that model — F logo in a circle, FLIXTENDED pill, downloads circle.
- The player lost its blur completely, and the slab behind the controls is gone. Fullscreen controls sit in one long pill bar again, and the portrait player chips are visible pills.
- Discover and New & Hot headers settled: only the Discover heading pill floats while the rail scrolls away, the heading pill shrinks when you pick a filter (with Clear All on the right), and New & Hot titles are visible again in light mode. Selected segments no longer go dark in light mode.
- The login screen's wordmark is gold, the logo lost its white tile, and Sign out is a bright red solid button when glass is off.
- Viewing Insights tabs follow the bottom-nav model.

### 🪟 Glass, settled

- The glare saga is over: after four rounds of moving the light around, every painted highlight is gone. Glass now comes only from the translucent fill, the blur of what's behind it, a faint hairline and a soft shadow — the Instagram and Telegram model.
- Blur lives on pills only, and it's light — the player never blurs, and nothing blurs over moving video.
- Pills got their frosted blur back, on by default; turning Glassmorphism off gives you flat Material 3. Selected pills get the frosted treatment too.
- The blur was lightened once more after it felt heavy on the home screen.

### 📺 Continue Watching, finished properly

- Finishing a title used to break after the first one — only the first finished title ever stuck. That's fixed at the root: finished titles record properly now.
- A title with missing artwork used to vanish from your history instead of recording. It records now.
- There's a separate Watched row under Continue Watching, on Home and in My Flix, so finished titles have their own place.

### ⬇️ Downloads

- Downloads keep going in the background and resume themselves after a network drop. "Save a copy" is faster for single-file downloads, and if a download is waiting on the network it says so instead of looking stuck.

### 📱 Tablets

- On tablets in landscape, the watch page is two-pane now: video on the left, episodes and details beside it — no more forced fullscreen when you rotate.

### ❄️ Seasonal

- Snow falls with wind and depth now — near flakes drift more than far ones — and snow caps sit on the nav pill, the hero buttons and a few other surfaces while Christmas is live.

### 🔒 Privacy

- Anonymous usage statistics: the app counts how many people use it and which screens they open — nothing else. No watch history, no searches, no titles. You can turn it all off in Settings → Privacy.

### 🐛 Fixed

- A rare crash on the splash screen is fixed.
- The update screen is fixed: it used to show only one giant download button and nothing else. The version card, the required notice and the what's-new list are back, and the Download button is a proper glass pill at the bottom.
- The home screen no longer waits on a network check before showing your content — it loads straight away.
- The Live TV header is fixed: the back arrow sits centred in its circle, and the refresh button has room to breathe.
- Player controls no longer stick white after a tap — they stay glass, and the tap works the first time.
- The Watchlist button on the hero is readable again in light mode with glass off.
- The dark strip at the top of the screen in light mode is gone.
- If a channel has picture trouble, the app now says "Channel unavailable" instead of sitting on a black screen with sound.

## v4.4.2-beta+131 (2026-11-29)

The big catch-up — beta92 to beta129: the Material 3 redesign, live sports, new sources for old films, the Christmas hat, and a cleanup of the sources that didn't work. Plus two fixes on top: movie data keeps working when the main service is down, and Kaveri's quality list works on every sports server. And one fix in this beta: the update screen itself is fixed.

### 🔁 Movie data keeps working when the main service is down

- The app now has a backup route for its movie data. When the main service hits its daily limit, the app switches to a backup on its own — posters included — instead of Home failing with "Something went wrong". The backup is checked automatically, and when the main service is back, the app goes back to it.

### 🎄 Christmas

- The F logo on the Home screen wears a Santa hat while the Christmas theme is live (Dec 1–27). The launcher icon is untouched — the hat is in-app only, and it comes off by itself after Dec 27.

### 🎬 New ways to find films

- Travancore is here — old films from YouTube, inside the app. The old Malayalam films that were missing, like Kireedam, now play from official channels first. Full films from other channels count too if they pass the checks; clips, trailers and narrated story videos are kept out — a video has to be close to the film's length to count.
- Travancore plays first try now — Kireedam confirmed on the phone.
- Madurai joined for Asian dramas.
- Dwaraka, Ujjain and Thanjavur were tried in the betas and are gone in the final — they didn't work on Jio and aren't needed. Travancore and Madurai are the new sources that stay.

### 📡 Live TV

- Kaveri is a fourth live TV source — live sports. An Events screen shows today's matches, plus 99 sports channels.
- Kaveri actually plays now: the fix for its encryption means 17 of 28 channels played in testing, and a live ISL match streamed cleanly. Some channels still fail — dead links on their side, or ones that never finish loading.
- Kaveri's quality list now shows every quality the stream offers (240p to 1080p), like the LivXow app does — on the HLS servers and on the HD DASH servers alike. Before, it only showed Auto — now you can pick one yourself.
- Work on making live channels start faster ran through beta99–104, but they still don't start any faster in testing — that one's still open.
- Sony Pal still can't play — its format needs a decoder this phone doesn't have.

### 🎨 Material 3 redesign

- The whole app moved to Material 3: flat solid surfaces first, with glass kept only where it was circled — the hero Play button and the details chips — and the player keeps its own look.
- One gold everywhere now: the deep title gold (#D89838), solid, in both themes — so gold looks gold every day, on every screen.
- The bottom bar is rebuilt on the MidoriSU model: the selected tab is a solid gold capsule holding icon + label, the rest are bare icons. The capsule no longer gets cut off at the ends, the bar itself is solid (nothing shows through it), and tab switches use the Material 3 Expressive spring — the pill stretches toward the new tab and settles with a bounce.
- Tab switches slide now, and the splash F stays gold always.
- Headers are transparent floating bands everywhere: a glass circle on the left, a centre title pill, an action circle on the right. The Home header is rebuilt on that model — F logo in a circle, FLIXTENDED pill, downloads circle.
- The player lost its blur completely, and the slab behind the controls is gone. Fullscreen controls sit in one long pill bar again, and the portrait player chips are visible pills.
- Discover and New & Hot headers settled: only the Discover heading pill floats while the rail scrolls away, the heading pill shrinks when you pick a filter (with Clear All on the right), and New & Hot titles are visible again in light mode. Selected segments no longer go dark in light mode.
- The login screen's wordmark is gold, the logo lost its white tile, and Sign out is a bright red solid button when glass is off.
- Viewing Insights tabs follow the bottom-nav model.

### 🪟 Glass, settled

- The glare saga is over: after four rounds of moving the light around, every painted highlight is gone. Glass now comes only from the translucent fill, the blur of what's behind it, a faint hairline and a soft shadow — the Instagram and Telegram model.
- Blur lives on pills only, and it's light — the player never blurs, and nothing blurs over moving video.
- Pills got their frosted blur back, on by default; turning Glassmorphism off gives you flat Material 3. Selected pills get the frosted treatment too.
- The blur was lightened once more after it felt heavy on the home screen.

### 📺 Continue Watching, finished properly

- Finishing a title used to break after the first one — only the first finished title ever stuck. That's fixed at the root: finished titles record properly now.
- A title with missing artwork used to vanish from your history instead of recording. It records now.
- There's a separate Watched row under Continue Watching, on Home and in My Flix, so finished titles have their own place.

### ⬇️ Downloads

- Downloads keep going in the background and resume themselves after a network drop. "Save a copy" is faster for single-file downloads, and if a download is waiting on the network it says so instead of looking stuck.

### 📱 Tablets

- On tablets in landscape, the watch page is two-pane now: video on the left, episodes and details beside it — no more forced fullscreen when you rotate.

### ❄️ Seasonal

- Snow falls with wind and depth now — near flakes drift more than far ones — and snow caps sit on the nav pill, the hero buttons and a few other surfaces while Christmas is live.

### 🔒 Privacy

- Anonymous usage statistics: the app counts how many people use it and which screens they open — nothing else. No watch history, no searches, no titles. You can turn it all off in Settings → Privacy.

### 🐛 Fixed

- A rare crash on the splash screen is fixed.
- The update screen is fixed: it used to show only one giant download button and nothing else. The version card, the required notice and the what's-new list are back, and the Download button is a proper glass pill at the bottom.
- The home screen no longer waits on a network check before showing your content — it loads straight away.
- The Live TV header is fixed: the back arrow sits centred in its circle, and the refresh button has room to breathe.
- Player controls no longer stick white after a tap — they stay glass, and the tap works the first time.
- The Watchlist button on the hero is readable again in light mode with glass off.
- The dark strip at the top of the screen in light mode is gone.
- If a channel has picture trouble, the app now says "Channel unavailable" instead of sitting on a black screen with sound.

## v4.4.2 (2026-11-28)

The big catch-up — beta92 to beta129: the Material 3 redesign, live sports, new sources for old films, the Christmas hat, and a cleanup of the sources that didn't work. Plus two fixes on top: movie data keeps working when the main service is down, and Kaveri's quality list works on every sports server.

### 🔁 Movie data keeps working when the main service is down

- The app now has a backup route for its movie data. When the main service hits its daily limit, the app switches to a backup on its own — posters included — instead of Home failing with "Something went wrong". The backup is checked automatically, and when the main service is back, the app goes back to it.

### 🎄 Christmas

- The F logo on the Home screen wears a Santa hat while the Christmas theme is live (Dec 1–27). The launcher icon is untouched — the hat is in-app only, and it comes off by itself after Dec 27.

### 🎬 New ways to find films

- Travancore is here — old films from YouTube, inside the app. The old Malayalam films that were missing, like Kireedam, now play from official channels first. Full films from other channels count too if they pass the checks; clips, trailers and narrated story videos are kept out — a video has to be close to the film's length to count.
- Travancore plays first try now — Kireedam confirmed on the phone.
- Madurai joined for Asian dramas.
- Dwaraka, Ujjain and Thanjavur were tried in the betas and are gone in the final — they didn't work on Jio and aren't needed. Travancore and Madurai are the new sources that stay.

### 📡 Live TV

- Kaveri is a fourth live TV source — live sports. An Events screen shows today's matches, plus 99 sports channels.
- Kaveri actually plays now: the fix for its encryption means 17 of 28 channels played in testing, and a live ISL match streamed cleanly. Some channels still fail — dead links on their side, or ones that never finish loading.
- Kaveri's quality list now shows every quality the stream offers (240p to 1080p), like the LivXow app does — on the HLS servers and on the HD DASH servers alike. Before, it only showed Auto — now you can pick one yourself.
- Work on making live channels start faster ran through beta99–104, but they still don't start any faster in testing — that one's still open.
- Sony Pal still can't play — its format needs a decoder this phone doesn't have.

### 🎨 Material 3 redesign

- The whole app moved to Material 3: flat solid surfaces first, with glass kept only where it was circled — the hero Play button and the details chips — and the player keeps its own look.
- One gold everywhere now: the deep title gold (#D89838), solid, in both themes — so gold looks gold every day, on every screen.
- The bottom bar is rebuilt on the MidoriSU model: the selected tab is a solid gold capsule holding icon + label, the rest are bare icons. The capsule no longer gets cut off at the ends, the bar itself is solid (nothing shows through it), and tab switches use the Material 3 Expressive spring — the pill stretches toward the new tab and settles with a bounce.
- Tab switches slide now, and the splash F stays gold always.
- Headers are transparent floating bands everywhere: a glass circle on the left, a centre title pill, an action circle on the right. The Home header is rebuilt on that model — F logo in a circle, FLIXTENDED pill, downloads circle.
- The player lost its blur completely, and the slab behind the controls is gone. Fullscreen controls sit in one long pill bar again, and the portrait player chips are visible pills.
- Discover and New & Hot headers settled: only the Discover heading pill floats while the rail scrolls away, the heading pill shrinks when you pick a filter (with Clear All on the right), and New & Hot titles are visible again in light mode. Selected segments no longer go dark in light mode.
- The login screen's wordmark is gold, the logo lost its white tile, and Sign out is a bright red solid button when glass is off.
- Viewing Insights tabs follow the bottom-nav model.

### 🪟 Glass, settled

- The glare saga is over: after four rounds of moving the light around, every painted highlight is gone. Glass now comes only from the translucent fill, the blur of what's behind it, a faint hairline and a soft shadow — the Instagram and Telegram model.
- Blur lives on pills only, and it's light — the player never blurs, and nothing blurs over moving video.
- Pills got their frosted blur back, on by default; turning Glassmorphism off gives you flat Material 3. Selected pills get the frosted treatment too.
- The blur was lightened once more after it felt heavy on the home screen.

### 📺 Continue Watching, finished properly

- Finishing a title used to break after the first one — only the first finished title ever stuck. That's fixed at the root: finished titles record properly now.
- A title with missing artwork used to vanish from your history instead of recording. It records now.
- There's a separate Watched row under Continue Watching, on Home and in My Flix, so finished titles have their own place.

### ⬇️ Downloads

- Downloads keep going in the background and resume themselves after a network drop. "Save a copy" is faster for single-file downloads, and if a download is waiting on the network it says so instead of looking stuck.

### 📱 Tablets

- On tablets in landscape, the watch page is two-pane now: video on the left, episodes and details beside it — no more forced fullscreen when you rotate.

### ❄️ Seasonal

- Snow falls with wind and depth now — near flakes drift more than far ones — and snow caps sit on the nav pill, the hero buttons and a few other surfaces while Christmas is live.

### 🔒 Privacy

- Anonymous usage statistics: the app counts how many people use it and which screens they open — nothing else. No watch history, no searches, no titles. You can turn it all off in Settings → Privacy.

### 🐛 Fixed

- A rare crash on the splash screen is fixed.
- The home screen no longer waits on a network check before showing your content — it loads straight away.
- The Live TV header is fixed: the back arrow sits centred in its circle, and the refresh button has room to breathe.
- Player controls no longer stick white after a tap — they stay glass, and the tap works the first time.
- The Watchlist button on the hero is readable again in light mode with glass off.
- The dark strip at the top of the screen in light mode is gone.
- If a channel has picture trouble, the app now says "Channel unavailable" instead of sitting on a black screen with sound.

## v4.4.2-beta+125 (2026-11-28)

The big catch-up — beta92 to beta125: the Material 3 redesign, live sports, new sources for old films, and the Christmas hat.

### 🎄 Christmas

- The F logo on the Home screen wears a Santa hat while the Christmas theme is live (Dec 1–27). The launcher icon is untouched — the hat is in-app only, and it comes off by itself after Dec 27.

### 🎬 New ways to find films

- Travancore is here — old films from YouTube, inside the app. The old Malayalam films that were missing, like Kireedam, now play from official channels first. Full films from other channels count too if they pass the checks; clips, trailers and narrated story videos are kept out — a video has to be close to the film's length to count.
- Four more sources joined: Madurai for Asian dramas, Dwaraka for films and TV in general, and Ujjain and Thanjavur for Indian films.
- Travancore plays first try now — Kireedam confirmed on the phone. Ujjain skips links that can't play (zipped files, and video formats this phone can't decode) and picks the standard format first.
- Honest note: a few of the new sources are shaky on Jio. Dwaraka often finds nothing, and Thanjavur still comes up empty on some networks — its rebuild didn't fully land. Travancore is the reliable one for old films.

### 📡 Live TV

- Kaveri is a fourth live TV source — live sports. An Events screen shows today's matches, plus 99 sports channels.
- Kaveri actually plays now: the fix for its encryption means 17 of 28 channels played in testing, and a live ISL match streamed cleanly. Some channels still fail — dead links on their side, or ones that never finish loading.
- Work on making live channels start faster ran through beta99–104, but they still don't start any faster in testing — that one's still open.
- Sony Pal still can't play — its format needs a decoder this phone doesn't have.

### 🎨 Material 3 redesign

- The whole app moved to Material 3: flat solid surfaces first, with glass kept only where it was circled — the hero Play button and the details chips — and the player keeps its own look.
- One gold everywhere now: the deep title gold (#D89838), solid, in both themes — so gold looks gold every day, on every screen.
- The bottom bar is rebuilt on the MidoriSU model: the selected tab is a solid gold capsule holding icon + label, the rest are bare icons. The capsule no longer gets cut off at the ends, the bar itself is solid (nothing shows through it), and tab switches use the Material 3 Expressive spring — the pill stretches toward the new tab and settles with a bounce.
- Tab switches slide now, and the splash F stays gold always.
- Headers are transparent floating bands everywhere: a glass circle on the left, a centre title pill, an action circle on the right. The Home header is rebuilt on that model — F logo in a circle, FLIXTENDED pill, downloads circle.
- The player lost its blur completely, and the slab behind the controls is gone. Fullscreen controls sit in one long pill bar again, and the portrait player chips are visible pills.
- Discover and New & Hot headers settled: only the Discover heading pill floats while the rail scrolls away, the heading pill shrinks when you pick a filter (with Clear All on the right), and New & Hot titles are visible again in light mode. Selected segments no longer go dark in light mode.
- The login screen's wordmark is gold, the logo lost its white tile, and Sign out is a bright red solid button when glass is off.
- Viewing Insights tabs follow the bottom-nav model.

### 🪟 Glass, settled

- The glare saga is over: after four rounds of moving the light around, every painted highlight is gone. Glass now comes only from the translucent fill, the blur of what's behind it, a faint hairline and a soft shadow — the Instagram and Telegram model.
- Blur lives on pills only, and it's light — the player never blurs, and nothing blurs over moving video.
- Pills got their frosted blur back, on by default; turning Glassmorphism off gives you flat Material 3. Selected pills get the frosted treatment too.
- The blur was lightened once more after it felt heavy on the home screen.

### 📺 Continue Watching, finished properly

- Finishing a title used to break after the first one — only the first finished title ever stuck. That's fixed at the root: finished titles record properly now.
- A title with missing artwork used to vanish from your history instead of recording. It records now.
- There's a separate Watched row under Continue Watching, on Home and in My Flix, so finished titles have their own place.

### ⬇️ Downloads

- Downloads keep going in the background and resume themselves after a network drop. "Save a copy" is faster for single-file downloads, and if a download is waiting on the network it says so instead of looking stuck.

### 📱 Tablets

- On tablets in landscape, the watch page is two-pane now: video on the left, episodes and details beside it — no more forced fullscreen when you rotate.

### ❄️ Seasonal

- Snow falls with wind and depth now — near flakes drift more than far ones — and snow caps sit on the nav pill, the hero buttons and a few other surfaces while Christmas is live.

### 🔒 Privacy

- Anonymous usage statistics: the app counts how many people use it and which screens they open — nothing else. No watch history, no searches, no titles. You can turn it all off in Settings → Privacy.

### 🐛 Fixed

- A rare crash on the splash screen is fixed.
- The home screen no longer waits on a network check before showing your content — it loads straight away.
- The Live TV header is fixed: the back arrow sits centred in its circle, and the refresh button has room to breathe.
- Player controls no longer stick white after a tap — they stay glass, and the tap works the first time.
- The Watchlist button on the hero is readable again in light mode with glass off.
- The dark strip at the top of the screen in light mode is gone.
- If a channel has picture trouble, the app now says "Channel unavailable" instead of sitting on a black screen with sound.

## v4.4.2-beta+91 (2026-11-24)

Beta91 review round — Aadil's beta90 notes, all 7 items in one build.

### 🪟 Glass, your way
- New in Settings → Appearance: a Glassmorphism switch. On is the full frosted-glass look; off keeps every pill, circle and shape exactly where it is, only the blur goes away and surfaces become solid. Your choice, for lower-end phones and for light mode.
- The glass blur is lighter now — a light Gaussian blur instead of a heavy one, so it's cheaper on the GPU and still reads as frosted glass with the tint, border and shadow doing their part.

### 🎨 Material 3, finished
- With monochrome on, nothing gold survives in the player anymore — the last gold was hiding in the player's glass-control hairlines, and those now follow your phone's dynamic colour too.

### 📊 Viewing Insights
- The pill fills its space now: your weekly summary ("2h 58m this week • 2 completed") sits on the right side, so the right half is no longer dead blank space.

### 📡 Check server status, rebuilt properly
- "Providers list" is in its own pill now, and the total sits in a separate glass circle beside it — not tucked inside the same pill.
- Providers are grouped the One UI way, like the Settings groups: Online servers in one grouped block, Offline servers in another, each with its count on the right. No more one-pill-per-provider.

### 🐛 Fixed
- The back arrow on the provider-checking screen is back where it belongs — top left. It had drifted to the middle of the screen over the "Checking…" line.
- The External Subtitles sheet in light mode finally feels like part of the app: the sheet lifts off the background with a shadow and hairline border, the header pill has contrast against the sheet, the selected subtitle has a clear tint, and the bottom bar reads as a bar of its own.

### 📚 Your lists, themed for real
- A list now wears its own world inside it: DC lists float the bat, the S shield, the Flash bolt and the DC logo; Marvel floats the arc reactor, Cap's shield, the Hulk fist and the X-Men mark; John Wick floats the coat, the gun, the bullets and the pencil; Star Wars floats lightsabers in different colours. The app reads the list's name and picks the theme itself — no setup from you. Lists like "My favourites" stay exactly as they are.
- Suggested covers finally offer the real thing: if the list is about a franchise — by name, or because most of its films are — you'll see a franchise thumbnail, like a black cover with the Marvel logo or one that says "MCU". Same for DC, Star Wars, John Wick and the rest.

## v4.4.2-beta+90 (2026-11-24)

Beta90 review round — Aadil's beta89 notes, all 21 items in one build.

### 🎨 Material 3 everywhere
- With monochrome (dynamic colour) on, ALL gold now becomes your phone's dynamic colour — including the glow and border on the unselected category pills. The glass frost and blur stay exactly as they are; only the colour changes. Nothing is hardcoded to teal.
- Every back arrow in the app now sits in its own glass circle — the shared page bar defaults to it, and the last bare ones (playback loading, ad overlay, image viewer, import and deep-link pages) are done too.

### 🪟 Glass, finished properly
- Popup and sheet cards keep their glass — beta89 took it off the big grouped cards only, and this round puts it back on the title-preview sheet's Play button and every other sheet button.
- Glass lands on the screens that were still missing it: Check server status, the player page's server / Subtitles / Download pills, Check for update, and every "See all" button.

### 📋 My Flix
- The "My Flix" header is centred in its own glass pill. The Watchlist / Your lists / Downloads headings stay left, as they were.
- The menu groups are One UI-style plain groups now, and Viewing Insights is a lean pill button instead of a big card.
- Sign out is a centred pill — icon and text together in the middle, no more empty space on the right.
- Downloads "…" sheet: proper spacing from the edges, and every option is a true pill.

### 📊 Viewing Insights
- Header uses the header model (glass-circle back, centred title pill).
- The dark band inside the cards is gone — the glow lives on the card border now, not inside it.
- Icon tiles are circles everywhere, including the clapperboard tiles — the lock icon was already right, the rest now match it.
- Week / Month / Year / All time are one segmented group; Time / Titles / Taste / Patterns / Playback are small pills side by side.

### 📡 Check server status
- Providers split into Online servers and Offline servers, each with its count on the right, under a big "Providers list" pill carrying the total in a circle.

### 📚 Your lists
- Suggested covers finally make sense: a person's photo is only suggested when they show up in most of the list's titles — Brendan Fraser's list still suggests him, but an Oscar horror list no longer suggests one of its twelve directors.
- When nobody dominates, the list title picks a themed cover (horror, Marvel, Oscar…), and Suggested covers now offers several choices — a themed cover plus two collages — instead of one collage.
- Open a list and it wears its own theme inside that list only: Marvel red with sparkles, Star Wars with stars, horror with bats — the full seasonal-style effects, plus the colours. Lists like "My favourites" stay exactly as they are.
- Lists work on TV now too: a "Your lists" row on the Library screen, poster grid, and a TV cover picker (person, both collages, themed, posters). Creating and renaming lists still happens on the phone.

### 📺 TV details
- Trailer button joins Play, Restart, Episodes and My List.
- The phone's Details section is here too — movie info and social links, in the TV layout.

### 👤 Profile pictures
- Rukmini Vasanth's DP is now her in-character Kantara: Chapter 1 still as Kanakavathi, not the studio portrait.
- Indian actor DPs come first in the picker, then everything else.

## v4.4.1 (2026-11-06)

### 📺 TV
- The app now detects a TV at startup and opens in the TV layout by itself — no more opening in the phone layout on Android TV and Google TV, and no need to force TV mode in Settings.
- The TV home tile now shows the FliXtended ribbon banner instead of the old FlixQuest one.

## v4.4.0 (2026-11-05)

The big one: this release merges every upstream FlixQuest change from v4.3.1, rebuilt for FliXtended's Firebase backend, plus the TV and cross-device work that followed. Sign in on the TV with your phone, browse by country, and pick up where you left off on any device.

### 📺 TV sign-in with your phone

- The TV shows a QR code and an 8-character code. Type it in the phone app (Account › Sign in a TV) and the TV signs in as your account — full identity, not a guest. Codes last 10 minutes and work once.
- If the sign-in service can't be reached, the TV now shows a proper error with a Retry button instead of waiting silently forever. Retry keeps the same code.

### 🔍 TV Discover, New & Hot, and people

- Discover joins the TV rail. Browse by sort, genre, country, service, year, rating and status, with a live results grid.
- On the phone, Discover gains a country section — popular-country pills with flags, a "More countries" search, and removable filter chips.
- New & Hot joins the TV rail, between Series and Discover.
- Person pages on TV, with biography and their titles.
- TV title pages now show a cast row — open a person straight from a title.
- The TV spotlight now fits properly on short screens.

### 📡 Live TV

- Abay (NTV) joins Awash (DaddyLive) as a second live source — channels only, no schedule. Favourites and recents are kept per source, and the app remembers the source you last used.
- Streams now resolve with backups and a probe-first check, so a dead link falls over to the next working one faster.
- On the TV remote you can now pick channels, categories and backup streams from on-screen menus.

### 🔄 Pick up anywhere

- Continue Watching now resumes on the provider you actually watched on, across devices — and your position syncs across devices too, including downloads.
- Your audio language now syncs across devices, and the TV remembers your audio and quality picks per title.
- An episode downloaded on the phone now resumes on the TV from the same spot.

### 🌍 Languages and regions

- Italian and French join the app, alongside Arabic, English, Spanish and Hindi.
- Flag emojis replace the flag images throughout.
- Regional Top 10 rows (Malayalam, Tamil, Hindi, Telugu) appear on TV home, Movies and Series.
- The TV language picker shows flags.

### ✨ Seasonal effects on TV

- Seasonal effects (Diwali lights from Nov 6, and the rest of the seasonal pack) now show on TV, not just on the phone.
- Seasonal themes are effects only — bats, Diwali lights and the rest dress the screen while the base theme keeps its own colours.

### ⚙️ TV account and server status

- Manage account on the TV: edit profile (name, username, picture), change email, change password, and delete account. Deleting an account is a full wipe — profile, lists, bookmarks, watch history and everything else tied to it, gone together.
- Settings › About › Server status shows the health of every provider on the TV, with a re-check button.
- Hampi, Nalanda and Dholavira now appear in the TV server status list and in the TV provider-order dialog.
- "Not covered by this health check" is translated in all six languages on the TV server status screen.

### 🎨 TV polish

- The TV landing panel scrolls, so every option is reachable.
- The TV rail now says FLIXTENDED and the colour-theme name says FliXtended.
- The TV landing screen now says FliXtended TV, with the logo.
- TV sign-in no longer trips over the sign-in rules while signed out.
- The developer build's launcher label is wired properly (FliXtended Dev; needs a dev build to see it).

---

Upstream FlixQuest v4.3.1 merged in full, except Patreon Plus and the ad-blocker warnings. The QR flow and account management are rebuilt for FliXtended's Firebase backend rather than upstream's Laravel flow.

**Heads-up:** episode resume rows only work for downloads made on 4.4.0 or later — older downloads don't gain them retroactively.

## v4.3.9

A partial merge of upstream FlixQuest 4.3.0, with our Firebase setup kept
intact. Upstream 4.3.0 moved accounts, sync, settings and notifications to
its own Laravel backend — we did not take that path, so everything below
runs on Firebase exactly as before.

### ✨ Experience

- **Tablet side rail** — large screens (600dp and up) get a side rail
  layout.
- **Cleaner screens** — server status and update screens use the shared
  content width, and changelog headings render bold with no bullet dot,
  bullets as hyphens.
- **More languages polished** — English, Arabic, Spanish and Hindi
  updated with the new keys (hold speeds, See-all labels,
  subtitle-formats notice).

### 🎬 Watching

- **Hold-to-speed gestures** — long-press a side of the player (controls
  hidden) to speed up or slow down while you hold, with a speed pill and
  restore on release. Speeds are configurable in settings.
- **Keep-screen-on, done right** — playback wake-lock moved to a
  dedicated service for both the main player and live TV.
- **Subtitle picker** — restricted to `.srt`/`.vtt`, with a fallback for
  older Android.
- **Movies remember their provider** — if you switch a movie to Nalanda
  (or any other provider), the next time you open that movie it starts
  from that provider instead of restarting from the top of the list. The
  choice is remembered per movie, even across restarts. Series already
  had this feature; movies now match.
- **Trailers** — YouTube trailer filtering and launching, cleaned up.

### 🛋️ Big Screen

- **See-all screens** — trending, popular and top-10 rows on TV now open
  proper paged grids.

### 📥 Offline

- **Nalanda downloads fixed** — Netmirror serves signed MP4 files, but
  the download flow only understood HLS/DASH manifests and treated
  everything else as HLS, so it died on audio inspection. The flow now
  recognises single-file progressive streams, skips the audio-track
  sheet for them (the audio is already inside the file), and saves the
  whole MP4. HLS and DASH downloads behave exactly as before.
- **Downloads remember your spot** — stop a downloaded movie midway,
  close the app, reopen the download, and it picks up at the same spot.
  Finish past 85% (or let it finish) and the saved spot clears, so the
  next open starts at 0 — the same rule streaming already uses.
- **Hidden HLS segments** — segments tucked inside images (disguised
  segments) are now unwrapped for downloads.

### ⚙️ Behind the Scenes

- **New TMDB layer** — the app's TMDB calls now run on a dedicated
  client with proxy routing and caching. Our Cloudflare Worker stays the
  TMDB route, so behaviour on Jio is unchanged; this is groundwork that
  keeps TMDB loading reliable.
- **Scraper on the same network layer** — provider results now load
  through the same network client as TMDB, instead of a separate one.


## v4.3.8 (2026-10-24)

The first release built on the new lavender-and-gold identity. It merges every
upstream FlixQuest change since v4.3.7 (v4.2.2 and v4.2.3) with all of our own
work from the beta cycle — except the pieces we deliberately left out (see
below).

### Our changes (per beta, newest first)

**beta+34 (2026-10-24)** — the branding beta. See **Branding** below.

**beta+25 (2026-10-23)** — download audio-track selection
- When a movie or episode has more than one audio track (for example the
  Hindi/Tamil/Telugu/Malayalam dubs on Dholavira), the download screen now
  asks which language to save after you pick a resolution.
- Streams with only one audio track download exactly as before — no extra
  screens, no behavior change.

**beta+24 (2026-10-18)**
- The provider list now opens in a fixed, sensible order on fresh installs:
  Zeila first, then Abyssinia, Gura, Karamara, followed by our direct
  providers (Nalanda, Hampi, Dholavira) and the rest of the catalog.
- Your preferred subtitle language is now auto-selected when you switch
  providers mid-playback (the setting existed before but was never applied).
- Sticky provider per series: if you switch a show to Karamara and hit next
  episode, it stays on Karamara instead of restarting from the top of the
  list. The choice is remembered per series, even across restarts.

**beta+23 (2026-10-18)** — TheIntroDB v4 migration
- Skip-intro, recaps and credits keep working on the new v4 API (the old v3
  endpoints are being retired upstream).

**beta+22 (2026-10-18)** — first test build of the v4.2.2 merge
- Direct providers renamed to their new identities: Nalanda (was NetMirror),
  Hampi (was Castle), Dholavira (was MX Player).

*Note: versions +26 through +33 have no separate code changes in the history —
the number stepped straight from +25 to +34. The branding test APKs built on
Oct 24 (beta33/beta34) are all contained in the +34 branding commit.*

### Upstream FlixQuest 4.2.3 (by Beamlak)

Merged in full except the items listed under "Deliberately left out".
- **Choose your audio for downloads** — pick a soundtrack before downloading
  movies or episodes with multiple audio tracks.
- **Do Not Disturb while streaming** — optional setting (Android 10+) that
  quiets notification sounds and call banners during playback. Off by default.
- **Live TV improvements** — DLHD's updated streaming loader with
  playlist-token renewal, and faster channel starts (Player 1 first, backups
  discovered after playback begins).
- **Safer progress saving** — watch progress is saved in the background so it
  no longer gets lost when you leave the player quickly.
- **Automatic TMDB proxy** — the app now probes direct TMDB connectivity and
  only routes through a proxy when direct access fails, re-checking on
  network changes. (FliXtended keeps its Cloudflare Worker as the TMDB
  route, so behavior here is unchanged.)
- **Playback feedback prompt** — an occasional, optional "how was the
  stream?" prompt (at most once every few days) plus silent diagnostics to
  help track down buffering and audio issues.
- Analytics for streaming events moved from Firebase to the existing Mixpanel
  setup. No visible change.

**Deliberately left out of v4.3.8:**
- *Ad-blocker enforcement* — upstream stops playback and shows a
  "turn off your ad blocker" message when a blocker is detected. FliXtended
  does not do this: if you use an ad blocker, that's your choice.
- *Download link-recovery overhaul* — upstream's machinery for recovering
  expired download links was not taken; the download flow is otherwise
  unchanged.
- *In-player audio-track removal* — upstream 4.2.3 removed audio-track
  switching from the player; we kept it.

### Upstream FlixQuest 4.2.2 (by Beamlak)

- **My Sports** — pick your favourite sports and see them first in Live TV;
  sport grouping is more accurate.
- **Better recovery** — Retry works again, expired movie/episode links can
  refresh at your saved position, and streaming waits for your connection
  instead of giving up while offline.
- **Player polish** — Live TV keeps the screen awake, PiP hides menus and the
  next-episode overlay, and playback makes fewer background requests.
- **Android TV polish** — minor UI visibility and experience updates,
  per-device-CPU APK downloads on the update screen, and a Telegram channel
  invite with QR code.

### Branding

- New **ribbon "F" logo** across the app: launcher icons (all densities),
  TV banner, splash screens, and in-app marks. The old FlixQuest-derived
  marks are retired everywhere.
- **Lavender + gold theme** is now the default: lavender primary (selected
  category chips, active bottom-nav icon) with gold accents (badges).
  Your own color choice and Material You theming still override it — reset
  Settings → Custom color → Default to see the brand theme.
- **Stronger glass**: heavier frosted blur on the bottom nav bar and the
  scrolling home header, with a hairline edge highlight. Stays solid when
  reduced motion is on.
- Native splash screen follows the system theme (light/white in light mode,
  black in dark mode).
