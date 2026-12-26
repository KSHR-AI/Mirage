# Mirage for iOS

An endless feed of mini apps you play right on the page. Sign in with ChatGPT,
describe one, use it, and post it for others. Each generated app is one HTML
file that runs in an isolated web view.

- `ios/`: the SwiftUI app. `project.yml` generates the Xcode project.
- `app/api/mirage/` and `app/apps/`: accounts, feed, posting, reports, and the
  public index at `/apps`.
- `scripts/mirage/`: a local stand-in for OpenAI, and sample apps.

## Run it

```sh
MIRAGE_DEV_OIDC_ISSUER=http://localhost:4010 pnpm dev   # server on :3000
node scripts/mirage/openai-stub.mjs                     # test OpenAI on :4010
node scripts/mirage/seed.mjs                            # optional sample feed; add 40 for a long one
cd ios && xcodegen generate && open Mirage.xcodeproj
```

Debug builds use the server on `localhost:3000`. On the sign-in screen, turn on
**Use local test accounts** for the stub, or leave it off for real ChatGPT. Put
"usage limit", "not eligible", "unavailable", "cut off", or "refuse" in a
description to see how the app handles each. Release builds contain neither the
switch nor any local address.

## How the feed works

`FeedPager` decides what each touch does:

- Until someone touches the current app, a vertical swipe anywhere moves on.
- A tap, a hold, or a sideways drag starts playing. The app then gets every
  touch on it, so a drag in a game never skips to the next one.
- Mirage's bar sits below the app, never over it. A swipe on it, or its Next
  button, always moves on, so no app can trap anyone.

One app runs at a time. The next and previous ones are loaded, replaced by a
picture, and taken out of the window, which suspends their scripts and sound.
Anything further away is unloaded. Every one of them uses `MiniAppSandbox`.

`Feed` shows posts the person hasn't seen, newest first. When those run out it
says so once, then brings earlier ones back marked **Seen before**. Reported,
blocked, removed, and hidden posts never return. **Browse** and `/apps` list
every posted app.

`AppWriter` tells the model what suits the feed: an instant first screen, one
tap to start, no page scrolling, and any size from 320 by 420 points up.

## How sign-in works

The app registers itself with OpenAI as `dynamic_agent_client`, which accepts
only `http://127.0.0.1:<port>/auth/callback` as a redirect. `LoopbackServer`
listens there while the system sign-in sheet is open. Tokens stay in the
Keychain, and requests to OpenAI go straight from the phone.

Mirage's server receives only the ID token. `app/apps/accounts.ts` explains how
it rejects tokens issued to other apps.

## Server settings

The API and `/apps` stay off in production until `MIRAGE_APP_SECRET` is set.

| Variable                               | Purpose                                                                            |
| -------------------------------------- | ---------------------------------------------------------------------------------- |
| `KV_REST_API_URL`, `KV_REST_API_TOKEN` | Upstash Redis, shared with Arena under the `mirage:app:` prefix.                   |
| `MIRAGE_APP_SECRET`                    | 32+ random characters. Keys the account hashes: changing it orphans every account. |
| `MIRAGE_ADMIN_TOKEN`                   | 32+ random characters. Turns on the moderation API.                                |
| `MIRAGE_APPLE_TEAM_ID`                 | Lets `https://mirageml.com/apps/ID` links open in the app.                         |

## Moderation

Three reports from different people hide an app until someone reviews it. Apple
expects a timely answer to reports, and nothing notifies you yet, so check daily:

```sh
curl https://mirageml.com/api/mirage/moderation \
  -H "Authorization: Bearer $MIRAGE_ADMIN_TOKEN"
curl https://mirageml.com/api/mirage/moderation \
  -H "Authorization: Bearer $MIRAGE_ADMIN_TOKEN" \
  -d '{"appId":"ID","action":"remove"}'
```

Actions are `hide`, `restore`, `remove`, and `ban`. A ban also removes
everything that creator posted.

## TestFlight

In Xcode, choose your team, then Product > Archive > Distribute. From Linux,
with an App Store Connect API key:

```sh
lim xcode build ios --scheme Mirage --configuration Release --sdk iphoneos \
  --upload-to-appstore --auto-build-number --team-id "$APPLE_TEAM_ID" \
  --asc-key-id "$ASC_KEY_ID" --asc-issuer-id "$ASC_ISSUER_ID" \
  --asc-key path/to/AuthKey.p8 --entitlements ios/Mirage/Mirage.entitlements
```

The App ID needs the Associated Domains capability, and the server must be live
first: release builds always use mirageml.com.
