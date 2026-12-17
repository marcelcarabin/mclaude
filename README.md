# Mquota

A macOS menu bar widget that shows Claude Code usage: the 5-hour session window and the 7-day window, as `28/45` with the time until the session resets.

## Install

1. Run `./build.sh`. It compiles `Sources/main.swift` and writes an ad-hoc signed `Mquota.app` to `~/Applications` (or to the path you pass as the first argument). No release download is published.
2. Open `Mquota.app`. It is not notarized, so the first time macOS blocks it: open System Settings → Privacy & Security and choose Open Anyway, or run `xattr -dr com.apple.quarantine ~/Applications/Mquota.app`.
3. Open its menu and turn on **Status Line Hook**.
4. Use Claude Code. The numbers appear after the next reply.

Needs macOS 14 or later and a Claude subscription plan (Claude Code reports rate limits only for those).

## How it works

Claude Code gives its rate limits only to the status line command. The hook sets Mquota as that command in `~/.claude/settings.json`. Mquota saves the numbers to `~/.claude/rate-limits.json`, then runs the status line command you had before and shows its output, so your own status line keeps working. Without one it prints a short line of its own.

Mquota keeps the status line command you had before in `~/.claude/mquota.json`, and removes that file when the hook is turned off. Turning the hook off puts your command back.

Before each change to `settings.json`, Mquota keeps two backups. `~/.claude/settings.json.mquota-backup` is the file as it was before Mquota first changed it; it is created once and never overwritten. `~/.claude/settings.json.mquota-backup-last` is the file as it was before the most recent change. The change rewrites `settings.json` with sorted keys.

Turn the hook off in the app's menu before you delete the app. Otherwise the Claude Code status line keeps pointing to a binary that no longer exists.

Nothing leaves your Mac: Mquota makes no network requests.

## Build

`./build.sh` builds `Mquota.app` into `~/Applications`. `./release.sh` builds a universal app and `dist/Mquota-<version>.zip`.

Red numbers start at 90%. Change that with `defaults write com.marcelcarabin.mquota warnAt 80`.

This is an unofficial tool. It is not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic, PBC.

## License

MIT. See [LICENSE](LICENSE).
