# Mirage for iOS

An endless feed of small games you play right on the page. It has two places:

- **Feed**: swipe through full-screen games, like them, and share them by link.
- **You**: describe a game and ChatGPT makes it with your own plan. Your games
  and the ones you liked live here. Play them, change them, and share them.

Each game is one HTML file that runs in an isolated web view. When adding
something, choose the version with fewer things on screen.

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
description to see how the app handles each, and "slowly" for a longer wait. Release builds contain neither the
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
says so once, then goes around again. Reported, blocked, removed, and hidden
posts never return, and neither do versions made from them. `/apps` on the web
lists every posted game.

Likes are kept on the phone, so they work signed out and nobody else sees them.

## How making works

`Workshop` is one game being made or changed. `AppWriter` holds the prompt, which
covers both the feed's rules (an instant first screen, one tap to start, any size
from 320 by 520 points up) and how a game should look and feel.

A game takes ChatGPT three to four minutes, so `MakingView` is a small game of its
own, and the person can go back to the feed meanwhile. `BackgroundTime` keeps the
request alive when Mirage isn't on screen. If iOS cuts it off anyway, it starts
over once. If Mirage is closed, the idea is kept for next time.

Changing your own game updates it. The model is asked for find-and-replace edits
(`AppEdits`), so the rest of the game stays exactly as it was. If an edit doesn't
fit, or the scripts no longer parse, the whole game is written again. Changing
someone else's makes a new one that credits the original, and is always written
in full.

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

Three reports from different people hide an app until you look at it.
Reports from people who aren't signed in count as one between
them. Apple expects a timely answer to reports, and nothing notifies you yet, so
check daily:

```sh
# Recent reports, and everything hidden now
curl https://mirageml.com/api/mirage/moderation \
  -H "Authorization: Bearer $MIRAGE_ADMIN_TOKEN"
# One app and its code, even a hidden one
curl "https://mirageml.com/api/mirage/moderation?app=ID" \
  -H "Authorization: Bearer $MIRAGE_ADMIN_TOKEN"
curl https://mirageml.com/api/mirage/moderation \
  -H "Authorization: Bearer $MIRAGE_ADMIN_TOKEN" \
  -d '{"appId":"ID","action":"remove"}'
```

- `hide` takes an app and everything made from it out of the feed.
- `restore` brings them back.
- `remove` deletes the app, and hides those made from it for a look.
- `ban` also blocks its creator and deletes everything they posted. It works
  from a report even if they deleted the app.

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

For App Privacy in App Store Connect, declare User ID and Other User Content,
both linked to the person, for app functionality, with no tracking.
`PrivacyInfo.xcprivacy` says the same. The app uses only Apple's encryption, so
export compliance is answered in `Info.plist`.

What to ask testers:

> Play a few games, like one, then open You and describe your own. You need
> ChatGPT Plus or Pro to make games; playing needs nothing. Change your game,
> undo it, share it, and send someone the link. Tell us where you hesitated.

Nobody has tried these yet, so ask the first testers to:

- Play on a real iPhone, with sound on: haptics, volume, smoothness, heat.
- Leave the app while a game is being made, and come back a few minutes later.
- Make their own version of someone else's game.
- Sign out, sign in again, and make another game.
- Make several changes to one game. Does each do what it says and leave the rest
  alone?
