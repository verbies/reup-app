# Reup

Personal restock and repost tracker for Depop, for iPhone (made for iPhone Duo).

## Changing the app
- **Look, layout, wording, email rules:** edit `index.html` or `core.js`, raise the number in `<meta name="reup-build">`, push to `main`. The app downloads the new version from GitHub Pages the next time it opens. No new IPA.
- **Anything native** (`Reup/`, `ReupLive/`, `Shared/`, icons): needs a new IPA. Bump `B` in `tools/make_project.py`, run it, push. GitHub Actions builds it to the `ipa` branch; Codemagic builds it with the newest Xcode.

## Parts
| Path | What |
|---|---|
| `index.html` | The whole interface |
| `core.js` | Reads Depop emails, writes notification and Live Activity text |
| `Reup/` | App: web view, notifications, read-only IMAP, icon switching |
| `ReupLive/` | Lock Screen and Dynamic Island cards |
| `icons/`, `tools/icons.mjs` | 4 icon styles x 12 colors |
| `tests/` | Email tests and a fake mailbox for the simulator test |

Mail access uses only `LOGIN`, `CAPABILITY`, `EXAMINE`, `UID SEARCH`, `UID FETCH BODY.PEEK`, `IDLE` and `NOOP`, so it can't change the mailbox. The password is kept in the iPhone's Keychain.

## Online checker
`server/checker.js` runs on Cloudflare (one Durable Object). It keeps a read-only line open to the mailbox, reads Depop emails with the same `core.js`, and sends live cards through Apple push (APNs). Build: `tools/build_server.sh`. Test: `WRANGLER=... node tests/server.test.mjs`.
The app pairs with it once; it stores the login only in that Cloudflare account, and turning online alerts off deletes it.

## Instant alerts with Reup closed
A Shortcuts automation (iOS 27, trigger: Notification from Depop) runs the Reup action "Show Depop alert". iPhone runs it with Reup closed and lets it start a live card, so it needs no push key and no server. The checker in `server/` is only for certificates whose owner has an APNs key.

While Reup is in the app switcher it checks the mailbox itself (location keeps it awake), and the automation only steps in when that is off, in Low Power Mode, or when Reup is swiped away.

## Keyboard
`ReupKeys/` is a custom keyboard that keeps texts as bubbles and types them whole. It has its own storage. Where the signing allows a shared Keychain entry it stays in step with Reup, otherwise the clipboard or a file carries everything (`Shared/KeySet.swift`).
