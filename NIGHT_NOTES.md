# Night Shift — handoff notes

Work done on branch `night-shift`. Two features, both verified on the iPhone 17 Pro
simulator (iOS 26). Nothing here touches `ship.sh`, device signing, or release behavior.

---

## Phase 1 — Replay Mode (DEBUG only)

Drives the **entire ride pipeline** off the recorded `Testing/route.gpx` instead of real
GPS, with the Anthropic (Grok) and Hume calls stubbed so a replay costs **zero API credits**.
All of it is compiled out of release builds (`#if DEBUG`), so it can never ship or run on a
device. Verified: clean DEBUG **and** Release builds; a 1× simulator replay produced 3
distinct narration triggers (welcome + two rolling) plus POI approach detection, all with the
network stubbed.

### How to use it
1. Run a **Debug** build on the simulator (Xcode, or `xcodebuild … build` then install).
2. Open the app → **Settings** (gear). Under **REPLAY (DEBUG)**:
   - Pick a speed: **1×** (real time) or **10×**.
   - Flip **Replay route.gpx** on. The app starts a ride and begins feeding simulated
     fixes; no GPS permission dialog appears.
3. Watch the in-app **Console** (bottom of Settings) — or stream the unified log from a
   terminal:
   ```sh
   xcrun simctl spawn booted log stream --style compact \
     --predicate 'subsystem == "com.mossein.ridecast"'
   ```
   You'll see `⟦replay⟧` lines, the **full prompt that would have been sent** to the model,
   `script ▸ …`, and `RideEngine: ▶ <place>` for each narration.
4. Flip the toggle off to end the ride (a stubbed sign-off plays).

### Speed note (important)
Narration cadence is gated by the **real wall clock** (the global 3-min cooldown and the
welcome→rolling pacing of ~50 s then ~4 min). Those cooldowns were left exactly as-is — not
weakened to pass the check. Consequences:
- **1× is the honest end-to-end run.** Welcome fires immediately, the first rolling narration
  ~1.5–2 min in, the third by ~6 min. POI triggers interleave as cooldowns clear.
- **10× compresses the route to ~3.8 min**, which is *shorter* than the narration cadence, so
  you'll see the welcome + ~1 rolling narration before the route ends, and POI triggers are
  mostly suppressed by the still-real-time cooldown. Use 10× for a quick "does it move?"
  smoke test; use **1×** to see ≥3 narrations.

### Headless verification (no tapping)
A DEBUG launch argument auto-starts replay, for CI/CLI checks:
```sh
xcrun simctl launch booted com.mossein.ridecast -ReplayAutostart YES
```

### How it's built
- `Ridecast/Engine/ReplayMode.swift` — entire file is `#if DEBUG`.
  - `ReplayController` (`@MainActor @Observable`): parses the GPX, interpolates the sparse
    2-min waypoints into ~5-second samples with realistic per-segment speed + course, and
    injects them into `LocationEngine` on a timer (real interval = sim Δt ÷ speed).
  - `ReplayFlags`: an `Atomic<Bool>` the off-main network clients read to know they're
    stubbing, a canned script string, and a real **silent MP3** (≈0.4 s) so playback actually
    completes and fires `onPlaybackFinished` — otherwise the pipeline would deadlock on a
    never-finishing narration.
- `LocationEngine.injectSimulatedLocation(_:)` — DEBUG-only; routes a fix through the same
  fan-out the real `CLLocationManager` delegate uses.
- `GrokClient` / `HumeClient` — short-circuit to the stub (logging the would-be prompt) when
  a replay is active.
- `DebugLog` now mirrors every line to `os.Logger` (subsystem `com.mossein.ridecast`) so logs
  are visible outside the app.
- `Testing/route.gpx` is bundled as an app resource (inert data; only the DEBUG code reads it).

---

## Phase 2 — Per-user Spotify auth (PKCE)

Replaced the hardcoded personal refresh token with a real **Authorization Code + PKCE** flow.
**No client secret is in the app anymore** (`spotifyClientSecret` / `spotifyRefreshToken` are
gone). The per-user refresh token is obtained in-app and stored in the **Keychain**. Every
Spotify failure path is still nil-safe, so a Spotify problem can never block a narration.

### What changed
- `Ridecast/Services/SpotifyAuth.swift` (new):
  - `SpotifyAuthController` — presents the auth page via `ASWebAuthenticationSession`
    (callback scheme `ridecast`), handles the redirect, exchanges the code, and publishes
    `isConnected` for the UI.
  - `PKCE` — S256 verifier/challenge.
  - `KeychainStore` + `SpotifyTokenStore` — generic-password wrapper for the refresh token.
- `Ridecast/Services/SpotifyClient.swift` — reworked: PKCE token endpoint (client id in the
  body, **no Basic auth / no secret**), reads the refresh token from the Keychain on demand,
  persists a rotated refresh token if Spotify returns one, and `exchangeCode(…)` for the code
  exchange.
- `Ridecast/Info.plist` — registers the `ridecast` URL scheme (`CFBundleURLTypes`).
  Redirect URI: **`ridecast://spotify-callback`**.
- `SettingsView` — a **MUSIC → Spotify** row showing Connected / Disconnected with a
  Connect button (presents the auth page) and a Disconnect action (clears the Keychain).
- `Secrets.swift` (gitignored, local only) — dropped the secret + refresh token; kept the
  public `spotifyClientId`. `Secrets.example` updated to match.

### Verified
- Clean DEBUG + Release builds.
- Tapping **Connect** presents the Spotify authorization page — the
  `ASWebAuthenticationSession` consent sheet ("'Ridecast' Wants to Use 'spotify.com' to Sign
  In") appears, and the logged authorize URL carries every PKCE param (`code_challenge_method=
  S256`, `code_challenge`, `state`, `redirect_uri=ridecast://spotify-callback`,
  `scope=user-read-currently-playing`).
- The **code-exchange + Keychain path** was exercised end-to-end against a **stubbed token
  response** (DEBUG): canned response parsed → refresh token written to the Keychain →
  `connected ✓`.

### ⚠️ TO FINISH IN THE MORNING

1. **Register the redirect URI on the Spotify dashboard** (required before real login works):
   - https://developer.spotify.com/dashboard → the Ridecast app → **Edit Settings** →
     **Redirect URIs** → add `ridecast://spotify-callback` → **Save**.
   - Confirm the dashboard **Client ID** matches `Secrets.spotifyClientId`.
2. **Do the real login once** (couldn't be done unattended — needs your credentials):
   - Run a Debug build on the simulator or a device.
   - Settings → **MUSIC → Spotify → Connect** → tap **Continue** on the consent sheet → log
     in to Spotify → approve. The row should flip to **Connected**.
   - Start something playing in Spotify, then start a **real ride** (not Replay Mode —
     replay stubs the narration, so test Spotify against a live ride). Confirm the log shows
     `RideEngine: now playing — <Track — Artist>` and the track surfaces in a narration.
3. **Headless DEBUG checks** still available if useful:
   - `-SpotifyConnectAutostart YES` → auto-presents the auth page.
   - `-SpotifyStubExchange YES` → runs the stubbed code-exchange + Keychain store.
4. **Rotate the old credentials.** The previously hardcoded **client secret** and personal
   **refresh token** are still in git history (`de0c5f6` and earlier `Secrets.swift`, and the
   `Testing/spotify_auth.py` helper). Since they were committed at some point, consider
   regenerating the client secret in the Spotify dashboard. `Testing/spotify_auth.py` is now
   obsolete (it used the secret-based flow) — safe to delete once real login is confirmed.

---

## Open items / nothing-blocking
- `Testing/route.gpx` ships in the release bundle as inert data. Harmless, but could be
  excluded later if you want a leaner release IPA (XcodeGen can't easily gate a resource by
  build config, so it was left in).
- Real Spotify login is the only step that genuinely needs a human (credentials) — see above.
- `Testing/spotify_auth.py` can be removed after the in-app flow is confirmed.
