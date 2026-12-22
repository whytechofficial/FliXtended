# Antigravity Task — Beta 158 (4.4.4+158)
Decided by Aadil + Vision Dec 22, 2026, from beta 157 on-device tests.
Save on PC as C:\code\FliXtended\antigravity-task-beta158-2026-12-22.md
Build on beta 157 working tree. Do NOT pull/reset GitHub main (4.4.4+150).
Do NOT commit, push, merge, or upload anything.
READING ORDER: implement ALL sections in this note (Fixes 1–8 + 2B) before
running the Tests / Build + verify + report sections — those apply once,
at the end, after everything above them is also done.
Vision investigated; builder only builds. Exact endpoints/headers below
come from live probes Dec 22 — implement as written, do not re-probe
your way to different values. If a live value differs at build time,
report it plainly in the final report, do not silently substitute.

## Beta 157 device results (Moto Edge 50, Dec 22)
- FAIL first-launch Travancore: first open after install-over failed
  again (same as beta 156). Kill/reopen behaviour unchanged.
- FAIL Kanchipuram complete: Premalu, Scene, Avengers: Endgame, AND
  Manjummel Boys all "Failed to switch provider" on device.
- FAIL Nalanda Premalu (Scene already known failing). Hampi picked the
  WRONG Premalu (an Aha movie, not Premalu 2024).
- PASS Personalized Home: For You present, Top 10 in India Today chips
  swap all languages — but slow to load/respond (video evidence).
- PASS awards rows placement above Streaming services: PERFECT, keep.
- Surprise chip works but hidden behind horizontal scroll — nobody
  will find it. Notify me pill moved right, stranded space now on the
  left — still looks like an intruder. Both redesigned below (Aadil's
  decisions, Dec 22).

## Hard rules (unchanged)
- Beta: versionName stays `4.4.4`, versionCode `158` (pubspec
  `4.4.4+158`). Verify with aapt2 — never ship a versionCode-1 APK.
- Signed prod release APK, JioFix key, ABIs arm64-v8a + armeabi-v7a +
  x86_64.
- Provider/player changes ONLY as specified in this note.
  Kaveri/Ganga/TMDB-chain untouched except the alternative-titles
  lookup in Fix 1.6 if it must ride the existing TMDB chain.
- No BotGuard / PO-token minter. No new permissions.
  No SCHEDULE_EXACT_ALARM.
- Travancore stays out of changelogs. Gold #D89838, charcoal #111315,
  M3 solid, pill-only blur sigma 8, no player blur, TV old layout
  (expanding pill bar and Notify icon are mobile-only; TV unchanged).
- Never print keystore passwords or secrets. Never extract/embed
  MovieBox mobile/TV app signing keys — those families are documented
  in the investigation and are OFF LIMITS.
- No build_runner unless a changed file genuinely requires it —
  report if so.
- Long Flutter commands in plain PowerShell from `C:\code\FliXtended`,
  one at a time (Antigravity for edits/short checks only).

## Fix 1 — Kanchipuram rework (complete failure on device)
Root causes (Vision live probes Dec 22, incl. movieboxonline.net
investigation): THE legacy play endpoint is DEAD — `subject/play`
returns 403 `PLAY_V2_REQUIRED`; play moved to an encrypted/signed
`subject/play/v2` protocol (step 0 below, implemented and verified
guest by Vision — this is very likely the complete on-device
failure). Beta 157 also hardcoded the player Referer host
`themoviebox.xyz` (now redirects; player domain rotates), used
`moviebox.ph` identity (Delhi HC Apr 2026 ISP-block list), and
header traps break search/play independently. MovieBox web mirrors
are ONE family, one catalogue, one BFF. Premium gate is real:
guest play capped `maxResolution:480` in playConfig — higher-
resolution URLs leak in the payload; do NOT use them, honest 480
labelling only (step 7). `/subject/download` empty for guests.
Rework `lib/video_providers/kanchipuram.dart` exactly as follows.

0. Play v2 protocol (MANDATORY — legacy `subject/play` must not be
   called; it 403s). Implement exactly:
   a. Crypto session: generate ephemeral ECDH P-256 keypair;
      `POST https://h5-api.aoneroom.com/wefeed-h5api-bff/play/crypto/session`
      body `{"v":1,"client_public_key":"<b64url uncompressed P-256 point>"}`
      → `kid`, `salt`, `server_public_key`, `site`; TTL 1800s,
      IP-bound (cache session in memory until expiry/failure; on
      play auth failure, new session + retry once).
   b. Shared secret = ECDH(client private, server public).
      HKDF-SHA256 (salt from response): AES-256-GCM key with info
      `["wefeed-play",1,kid,site]`, HMAC-SHA256 signing key with
      info `["wefeed-play-sign",1,kid,site]` (info encoding exactly
      as the web client / Vision probe — if encoding details are
      ambiguous in code, report, do not guess silently).
   c. Play: `GET /wefeed-h5api-bff/subject/play/v2?subjectId=&se=&ep=&detailPath=&streamSignType=1`
      (se/ep 0 for movies; series season/episode) with signed
      headers `X-Play-Key-Id`, `X-Play-Request-Id` (fresh per
      request), `X-Play-Sign-Version`, `X-Play-Timestamp`,
      `X-Play-Signature` (HMAC over the canonical request string
      with the signing key), `X-Play-Fingerprint`.
   d. Response payload is AES-256-GCM encrypted; decrypt with AAD
      `[1,kid,site,request_id]`, then parse streams/dubs/captions
      as before. Caption still needs the stream `id`.
   e. Use crypto primitives already in the dependency tree if
      present (pointycastle/crypto etc.); if a new dependency is
      genuinely required, report it plainly before adding — no
      silent dependency additions. Unit-test the protocol with
      fixed vectors/fixtures, no live network in tests.
   f. CDN byte delivery (hakunaymatata) was unverified from
      Vision's sandbox (426/429) — device test on Jio/Airtel
      decides; debugPrint stream host + status class on failure.
1. Player-domain discovery: on provider init,
   `GET https://h5-api.aoneroom.com/wefeed-h5api-bff/media-player/get-domain`
   → player domain (live Dec 22: `https://mzfi.me/`). Cache in memory
   300 seconds. Build play/caption Origin + Referer from the
   DISCOVERED domain:
   `Origin: {player}` and
   `Referer: {player}/movies/{detailPath}?id={subjectId}&type=/movie/detail`
   (series: `type=/tv/detail` — verify against a series subject and
   report what worked). On play 403 or 200-with-empty-streams:
   invalidate cache, rediscover once, retry play once. NEVER hardcode
   `themoviebox.xyz` or `mzfi.me` as the primary — mzfi.me only as the
   Remote Config fallback value below.
2. Identity / JWT bootstrap (search needs it): guest JWT via
   ranking-list bootstrap — call the ranking-list endpoint, read
   `X-Client-Token` response header, exchange/present it to obtain
   `x-user` header JSON → `token` → `Authorization: Bearer` on all
   BFF calls. Identity host default `h5.aoneroom.com`
   (`GET /home?host={identity}` where applicable) — NEVER
   `moviebox.ph` (India block). Cache JWT in memory; refresh once
   on 401/403 (re-run bootstrap), then fail honestly.
3. Headers on EVERY BFF call (search returns totalCount 0 without
   them): `x-client-info: {"timezone":"Asia/Kolkata"}`,
   `x-request-lang: en`, plus Bearer JWT. Play/caption additionally
   carry the discovered-domain Origin/Referer from step 1.
4. Search: `POST /subject/search` body `{"keyword":"…"}` ONLY — do
   not add page/perPage (caused 400/incomplete in probes; default
   perPage 24, use pager.nextPage only if paging is genuinely
   needed). Filter `subjectType` 1 (movie) / 2 (series); reject
   subjectType 6 (music) always. Strip `[Language]` and `[CAM]`
   suffixes before strict title compare, keep the language as the
   dub label. Normalized title match + year ±1. Dubs: separate
   subjects per language + type-0 audio dubs in detail; Original
   first, then hi/ta/te/ml/kn/en, cap 6, render "480p · Malayalam"
   style. Caption: pass the play stream `id` (empty id errors).
   Do NOT use `/subject/download` (empty for guests).
5. Search-miss fallback (Premalu fix — search returns only songs,
   no movie subject): if no strict search match, call
   `GET https://net78.cc/api/aoneroom/resolve?type={movie|tv}&title={title}&year={year}`
   trying title variants (TMDB title, original title,
   punctuation-stripped — "ARM", "Hanu Man"). On resolve hit, play
   DIRECTLY from subjectId/detailPath per dub — detail must NOT gate
   play (Premalu detail 404s, play returns 200 360/480).
6. Scene correction + alternative titles (fallback only): Scene
   EXISTS on MovieBox as its own film (hi/kn/ml/ta/te verified
   Dec 22) — it is NOT the Karuppu alias; earlier alias assumption
   was wrong, remove it. Karuppu is a separate film (hi/kn/ml/ta).
   Keep alternative-title retry ONLY as a generic last fallback:
   when search + resolve miss on the TMDB title, retry with TMDB
   alternative/original titles via the existing TMDB chain. NEVER
   hardcode Scene→Karuppu or any title pair.
7. Honest quality labelling: guest cap is 480p
   (`playConfig.maxResolution:480`); label returned qualities
   exactly as returned, never promise 720/1080. If a session returns
   higher (Manjummel returned 1080 in one Dec 22 probe), label what
   actually came back. Caption/description unchanged:
   "Movies & Series | Multi-audio dubs | Hindi · Tamil · Telugu ·
   Malayalam · Kannada".
8. Rate limiting: on HTTP 429 or connection reset, ONE retry with
   jittered backoff, then honest failure. debugPrint the exact
   failing step (search empty / resolve miss / play 403 / play empty
   / 429) — user message stays generic, no URLs in UI.
9. Remote Config (all rotatable without app update; defaults in
   code, RC overrides): `kanchipuram_api_hosts`
   `["h5-api.aoneroom.com"]`, `kanchipuram_host_identities`
   `["h5.aoneroom.com","movieboxapp.in","h5.inmoviebox.com"]`
   (fail over identity in order on JWT/search failure),
   `kanchipuram_player_domain_fallback` `"https://mzfi.me"`,
   `kanchipuram_resolve_host` `"net78.cc"`, `kanchipuram_enabled`
   (existing). Timezone/lang header values also RC-overridable
   strings. Register in `lib/services/app_remote_config.dart`
   alongside the existing keys; do not publish RC changes yourself —
   report the keys/defaults, Aadil/Vision publish.

Acceptance (device, Airtel/Jio): Premalu plays via play-v2 +
resolve path with Hindi/Tamil/Telugu/Malayalam entries; Manjummel
Boys plays (all five dubs); Scene plays as its own subject
(hi/kn/ml/ta/te); Endgame [Hindi] plays if matched (report
honestly if matching still misses — do not loosen matching to force
it); qualities honestly labelled ≤480p guest cap; kill/reopen
reuses cached player domain, JWT refresh works.

## Fix 2 — Nalanda fallback chain (Premalu + Scene)
Three NetMirror families; beta 157 used only family A (net78.cc)
and treated embed `noSource` as terminal. Premalu embed on net78
currently returns noSource ("still being added") though resolve is
exact with 5 dubs and streams play. Scene is absent from family A
entirely; it lives in the classic family (netmirror.fast /
net11.cc catalogue). Implement in
`lib/video_providers/netmirror.dart`, in this order per title:
(a) Family A embed: `GET /watch-tmdb/{tmdbId}?type=` scrape
    `data-et` → `GET /api/embed-tmdb/{id}?et=` → streams.
(b) On `noSource`/error: family A resolve
    `GET /api/aoneroom/resolve?type=&title=&year=` with title
    variants (TMDB title, original title, punctuation-stripped) →
    subjectId/detailPath + dubs → play per dub using the Fix 1
    Kanchipuram play flow (discovered player domain, headers).
    Share the play code; do not duplicate a second implementation.
(c) On resolve miss: classic family search
    `GET https://api2.imdb4.shop/api/search2/{query}?page=0`
    (suggest.php `?q=&p=12` maps to TMDB/IMDb ids for exact
    confirmation) → exact title+year match → per-language subject
    ids ("Scene [Hindi]" pattern). Play via watchbox/external.php
    iframe flow ONLY if streams can be extracted without hardcoding
    the token embedded in their public JS bundle — hardcoding that
    token is forbidden. If extraction is not clean, surface honest
    "not on Nalanda" and let Kanchipuram/Somnath cover Scene. Report which outcome you reached and why.
- Remote Config: `nalanda_api_hosts` `["net78.cc"]`,
  `nalanda_classic_search_host` `"api2.imdb4.shop"`,
  `nalanda_classic_play_hosts`
  `["bet.watch22.shop","play3.watch21.shop"]`. NEVER hardcode
  net11.cc (login/verify gate, no JSON API). net79.cc 302→net78 and
  netmirrorr.net (no /api/*) are not usable hosts.
- Cache resolve subjectId/detailPath per TMDB id (stable). NEVER
  cache embed noSource — retry next open (Premalu flipped within a
  day). debugPrint exact failing step (embed noSource vs resolve
  miss vs classic miss vs play 403); user message generic.

Acceptance: Nalanda Premalu plays (embed or resolve fallback) with
dubs listed; Scene plays via classic family OR honest not-found with
Kanchipuram (own subject) covering it — no generic "Failed to switch
provider" without a debugPrint step; kill/reopen reuses cached
resolve, noSource not cached.

## Fix 2B — NEW provider Somnath (MoonFlix orion, Aadil Dec 22)
MoonFlix aggregator, orion source only: HLS 1080p, true multi-audio
renditions, no login, no guest cap. Verified Dec 22: Premalu
ml/ta/hi, Manjummel Boys all five, Endgame hi/te/ta/en — all 1080,
segments 206. Scene/Karuppu carry only broken vega source there —
fall through honestly. New file
`lib/video_providers/somnath.dart`, registered EVERYWHERE
Kanchipuram is registered (names, provider_loader, category_order,
provider_choose, movie/tv loaders, server status mobile+TV, TV
provider-order dialog) — mirror Kanchipuram's registration list
exactly and report every file.
- Display name: Somnath. Caption: "Movies & Series | Multi-audio
  dubs | 1080p".
- API (no auth): `GET {apiBase}/api/stream?tmdb={tmdbId}&type=movie`
  (series: omit type, pass s/e season/episode params as the API
  expects — report exact series call that worked). Default apiBase
  `https://moon2377-001-site1.itempurl.com` — fragile trial-style
  hostname, domain rotation expected (moonflix.in is on a Delhi HC
  injunction list).
- Parse response sources; use ONLY source `orion`. If orion absent
  and only vega/quantum/other sources present, or HTTP 404/error:
  honest no-match, fall through to next provider — never surface
  broken vega streams.
- Orion stream: HLS master with EXT-X-MEDIA audio renditions;
  expose each audio language as a dub entry (Original first, then
  hi/ta/te/ml/kn/en, cap 6), quality labelled from the variant
  (1080p). ALL stream/segment requests carry
  `Referer: https://embed.filmu.in/` and
  `Origin: https://embed.filmu.in` (player headers via existing
  header mechanism).
- Remote Config: `somnath_api_base` (default above),
  `somnath_enabled` (default true), `somnath_referer`
  `"https://embed.filmu.in/"`. Host discovery: if apiBase fails,
  attempt discovery of current API host via the MoonFlix player
  `media.js` (fetch player page/script, extract api host) before
  failing; cache discovered base in memory. Report discovery
  outcome. Do not publish RC yourself — report keys/defaults.
- debugPrint exact step (api 404 / no orion / stream 403); user
  message generic. Matching is TMDB-id keyed — no title matching,
  no wrong-movie risk; still sanity-check returned title/year if
  payload carries them, reject gross mismatch.
Acceptance: Premalu/Manjummel/Endgame play 1080p via Somnath with
dub entries switching audio; Scene falls through honestly (no
broken vega); RC base override respected.

## Fix 3 — Expanding pill bar (Aadil's Option 1, Dec 22)
Problem: Surprise chip is hidden behind horizontal scroll; a lone
icon among text pills would look like a rebel, and adding it pushes
Categories off-screen. Aadil's design: icon-first pills, selected
pill expands to icon + name, everything visible, no scroll.
Fix in `lib/mobile/screens/home_screen.dart` (chips row):
- Six pills, all visible at once, NO horizontal scroll:
  All / Movies / Series / Live TV / Categories / Surprise.
- Unselected: icon only. Selected: icon + name, expanded.
  Tapping another pill animates: it expands (icon + name), the
  previously selected shrinks to icon only. Smooth width animation
  (AnimatedContainer/AnimatedSize or equivalent already in project
  style), gold/charcoal M3 styling unchanged, selected state styling
  as current chips.
- Icons: use Phosphor icons already available in the pinned
  phosphor_flutter version (grid/All, film/Movies, TV/Series,
  broadcast/Live TV, list/Categories, shuffle-or-dice/Surprise).
  Report the exact icons used; if any is missing in the pinned
  version, pick the nearest available and report it — do not add a
  new icon dependency.
- Behaviour unchanged: All/Movies/Series/Live TV filter as today;
  Categories keeps its dropdown; Surprise reuses the exact beta
  156/157 `lib/services/surprise_me.dart` behaviour (excludes
  Continue Watching / My List, opens detail directly, same empty
  snackbar). Surprise is an action, not a filter: tapping it must
  NOT become the selected/expanded pill — the current filter stays
  selected.
- Fallback (Aadil): if Option 1 renders too thick/wide on a typical
  phone width, fall back to Option 2 (selected pill name only, no
  icon; others icon only) and REPORT which option shipped and the
  measured total row width at 360dp and 412dp logical widths. Do not
  silently ship a scrolling row.
- TV Home chips: unchanged.

## Fix 4 — Notify me becomes action-row bell icon, unreleased only
Problem: Notify pill still stranded beside Play/Download (space
moved, not fixed) — "sits there like an intruder" (Aadil).
Fix in `lib/mobile/screens/title_details_screen.dart` +
`lib/widgets/notify_me_button.dart`:
- Remove the Notify pill from the Play/Download area entirely.
- Add a bell icon button into the existing action icon row
  (+ / list / trailers / share circles), same circle size/style.
  Filled/active state + tooltip/label when a reminder is set;
  tapping toggles set/cancel exactly as today (same local inexact
  09:00 release-day reminder, same permission-on-first-tap, same
  persistence across kill/reopen).
- Show the bell ONLY for unreleased titles (release date in the
  future / no playable release yet — reuse the existing condition
  that decided Notify visibility). After release it disappears
  completely; no placeholder, no gap.
- Play/Download row returns to exactly two buttons, full width as
  before beta 156.

## Fix 5 — Indian provider priority + Hampi wrong-match fix
- Default provider order for Indian movies/series (original language
  in hi/ta/te/ml/kn/bn/mr/pa/gu/or/as, or TMDB origin country IN —
  use whichever signal the existing code already has; report which):
  Nalanda → Somnath → Kanchipuram → Hampi → Travancore
  (Somnath above Kanchipuram: 1080p no-login vs 480p guest cap —
  Aadil Dec 22), then the rest in
  current order. This is the DEFAULT preference order only: user
  provider-order customisation, if set, still wins. All other
  content keeps the previous order exactly.
- Apply wherever default order is decided (provider sheet ordering +
  auto-pick/first-provider logic, mobile and TV provider-order
  defaults). Report every file touched.
- Hampi wrong Premalu: Hampi returned an Aha movie instead of
  Premalu (2024). Tighten Hampi matching to the standing rule:
  normalized name + year + runtime almost identical; reject on year
  mismatch, prefer original-language subject. If Hampi's catalogue
  genuinely lacks Premalu 2024, honest no-match beats wrong movie.
  Report what the wrong match was (title/year returned) if logs or
  code show it.

## Fix 6 — Home speed (Personalized Home slow to load/respond)
Beta 157 For You / Top 10 work but load and respond slowly (Aadil
video). Profile first, then fix the actual hot spots; report
before/after timings you can measure (debugPrint timestamps are
fine). Expected fixes, apply those that profiling confirms:
- Cache the taste profile: compute once, persist locally, recompute
  only when Continue Watching/history/watchlist changes — not on
  every Home build/rebuild.
- Lazy Top 10: load only the default chip's row initially; fetch
  other languages on first chip tap, cache per language for the
  session. Chip tap must respond immediately (skeleton/shimmer
  placeholder row while loading, never a frozen tap).
- Skeleton placeholders for For You / Top 10 rows while loading so
  Home layout does not jump; rows hide gracefully offline as today.
- No synchronous heavy work in build(): TMDB discover calls,
  profile math, and award backfill resolution must not block first
  frame or chip taps. Keep Continue Watching high, awards rows
  above Streaming services (PERFECT in beta 157 — do not move),
  poster-less award backfill bound as beta 157.

## Fix 7 — Indian awards chips, detail page only (Aadil, Dec 22)
Like Oscar/Emmy/Golden Globe chips on the detail page, show Indian
award wins: National Film Awards, Kerala State Film Awards,
Filmfare / Filmfare South. DETAIL PAGE ONLY — no Home rows, no
search badges, no card badges for Indian awards.
- Dataset: bundled JSON asset in the same style/location as the
  beta 156 awards dataset (e.g. `assets/awards/indian_awards.json`
  beside the existing file — match existing convention), keyed by
  TMDB id where known, else normalized title + year. Schema per
  entry: tmdbId (nullable), title, year, body
  (national|kerala_state|filmfare|filmfare_south), category,
  winner (person or film). Chips render body + category, e.g.
  "National Film Award · Best Feature Film",
  "Kerala State Film Award · Best Film".
- Vision has not supplied a finished dataset for this build.
  Therefore: implement the full structure (asset loading, lookup,
  chip rendering, tests) + a seed dataset with verified examples
  only — include Nanpakal Nerathu Mayakkam (Kerala State Film Award
  winner, per Aadil) and any other entries you can verify from a
  source you cite in the report. Do NOT invent winners. Report:
  seed entry count, sources used, and exactly what Vision must
  supply to bulk-fill (format is the schema above). A small honest
  seed + working structure beats a large fabricated dataset.
- Chips sit with the existing award chips on the detail page, same
  style; a title with both Oscar and Indian wins shows all.
  Offline-safe (bundled asset, no network).

## Fix 8 — First-launch Travancore still fails (diagnostics, low-risk)
Beta 157 cache-refresh did not fix first-open-after-install-over
Travancore failure. This build: diagnostics + low-risk only.
- Add debugPrint logging around first Travancore resolve/play after
  a versionCode change: cache state before/after refresh, resolve
  step outcomes, stream URL host/status class (never full signed
  URLs, never secrets), player error code. Goal: Aadil's next
  device log names the exact failing step.
- Low-risk fixes only (cache refresh on versionCode change class).
  Must NOT touch playback/download/resolve paths beyond logging +
  cache refresh. Travancore download is CONFIRMED working — do not
  break it. Report findings + what you would try next; any risky
  change waits for Aadil/Vision approval, not this build.

## Tests
- Add/update tests: Somnath (orion-only selection, vega fall-
  through, headers, RC base, dub ordering) and Kanchipuram
  play-v2 (crypto session request shape, HKDF/HMAC/AES-GCM with
  fixed vectors, signed headers present, legacy subject/play
  never called, JWT bootstrap order) plus Kanchipuram (headers
  present on BFF calls,
  search body keyword-only, subjectType filter, suffix stripping,
  search-miss resolve fallback, alias retry, player-domain
  rediscovery on play 403/empty, 429 backoff) with fakes/fixtures —
  no live network in tests. Nalanda fallback order
  (embed → resolve → classic) + noSource-not-cached. Expanding pill
  bar (six pills visible, selected expands, Surprise does not become
  selected). Notify bell (unreleased only, toggle persists).
  Indian priority order + Hampi year-mismatch rejection. Indian
  awards lookup + detail-only rendering. Home: taste-profile cache
  hit, Top 10 lazy chip load.
- Update existing expectations broken by these changes; report each
  test file changed and why.
- `flutter analyze --no-fatal-infos --no-fatal-warnings`: 0 errors.
- `flutter test --no-pub`: report exact pass/fail counts; the 8
  known pre-existing failures (external_play 2, translation_catalog
  1, vast_preroll 5) stay untouched and are reported as
  pre-existing. Any NEW failure is yours to fix before building.

## Build + verify + report
- Bump pubspec to `4.4.4+158` first.
- `flutter build apk --release --flavor prod --no-pub
  --target-platform android-arm,android-arm64,android-x64`
- Verify with aapt2/apksigner from
  `C:\Users\sibin\AppData\Local\Android\Sdk\build-tools\36.0.0\`:
  package `dev.beamlak.flixquest_v2.jiofix`, versionName 4.4.4,
  versionCode 158, signer CN=JioFix SHA-256 beginning `f206f8bb`,
  ABIs arm64-v8a + armeabi-v7a + x86_64, APK size bytes + delta vs
  beta 157 (109,645,187 bytes), APK SHA-256, no new permissions,
  no SCHEDULE_EXACT_ALARM.
- Report: files changed with locations; analyze/test counts; build
  verification fields above; pill-bar option shipped + measured row
  widths; icons used; Indian-priority signal used; Hampi wrong-match
  finding; Home before/after timings; Indian awards seed count +
  sources; Nalanda classic-family outcome; Somnath registration
  files + series API call + host-discovery outcome; play-v2
  crypto dependency used; first-launch diagnostic
  logging added; RC keys/defaults needing publish; deviations
  plainly. Changed files are not proof — Aadil's device test
  decides. Do not push to GitHub, do not merge, do not upload
  anywhere without Aadil's explicit go-ahead.
