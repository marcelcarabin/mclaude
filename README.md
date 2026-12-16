# Mquota

A macOS menu bar widget that shows Claude Code usage: the 5-hour session window and the 7-day window, as `28/45` with the time until the session resets.

## Install

1. Put `Mquota.app` in `/Applications` and open it. It is not notarized, so the first time macOS blocks it: open System Settings → Privacy & Security and choose Open Anyway, or run `xattr -dr com.apple.quarantine /Applications/Mquota.app`.
2. Open its menu and turn on **Status Line Hook**.
3. Use Claude Code. The numbers appear after the next reply.

Needs macOS 14 or later and a Claude subscription plan (Claude Code reports rate limits only for those).

## How it works

Claude Code gives its rate limits only to the status line command. The hook sets Mquota as that command in `~/.claude/settings.json`. Mquota saves the numbers to `~/.claude/rate-limits.json`, then runs the status line command you had before and shows its output, so your own status line keeps working. Without one it prints a short line of its own.

Turning the hook off puts your command back. The settings file as it was before each change is kept as `~/.claude/settings.json.mquota-backup`. The change rewrites `settings.json` with sorted keys.

Nothing leaves your Mac: Mquota makes no network requests.

## Build

`./build.sh` builds and installs to `~/Applications`. `./release.sh` builds a universal app and `dist/Mquota-<version>.zip`.

Red numbers start at 90%. Change that with `defaults write com.marcelcarabin.mquota warnAt 80`.

This is an unofficial tool. It is not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic, PBC.
