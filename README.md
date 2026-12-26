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
