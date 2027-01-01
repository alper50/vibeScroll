<div align="center">

# vibeScroll

**Your AI coding agents, living in the MacBook notch.**

See who is working, who is waiting on you, and how much quota is left.

[![Version](https://img.shields.io/github/v/tag/alper50/vibeScroll?label=version&color=5C50A0)](CHANGELOG.md)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="docs/images/demo.gif" alt="The notch shows two agents and their quota. One turns orange because it is waiting. Hovering opens the session list; a session is forked with one click, a teammate's shared session is dropped in, and a short card is read." width="800">

</div>

## Features

- **Every agent at a glance.** One chip per agent beside the camera, orange the moment it needs you. Subagents are counted too.
- **Quota, always in sight.** How much of your Claude Code and Antigravity allowance is used, while they work.
- **Jump to any session.** Hover, click a row, and its window comes forward.
- **Fork a session.** Carry on in a copy of a Claude Code conversation. The original stays as it is, and forking uses no quota.
- **Share a session.** Send a Claude Code conversation as one file. Your teammate drops it on their notch and picks up where you left off. [How sharing works](docs/sharing.md)
- **Queue tasks.** Spend quota that would otherwise expire. Each task runs in its own git worktree, and nothing is pushed or merged.
- **Sounds.** Know without looking when an agent finishes, needs input or runs out of quota.
- **Something to read.** Short facts about TV shows while you wait. They never open by themselves.

English and Turkish, following your Mac's language.

## Install

You need macOS 13 or later, a MacBook with a notch, and Xcode.

```bash
git clone https://github.com/alper50/vibeScroll.git
cd vibeScroll
./scripts/build-app.sh
open build/vibeScroll.app
```

Settings opens on first launch. Under **Integrations**, install the hook for each agent you use. Quota tracking is off until you turn it on under **Quota**.

With the lid closed on an external display, vibeScroll moves to the menu bar.

## Supported agents

| | Live status | Quota | Fork and share |
| --- | :---: | :---: | :---: |
| **Claude Code** | ✓ | ✓ | ✓ |
| **Antigravity** | ✓ | ✓ | |
| **Codex, Gemini CLI, Cursor, Windsurf, Copilot, Kiro, Droid, Opencode, Grok Build, Pi** | ✓ | | |

For anything else, wrap the command: `vibescroll run -- <your command>`

## Privacy

Sessions are read on your Mac and stay there. vibeScroll goes online to fetch its cards and, only if you turn on Claude quota tracking, to ask Anthropic how much is left. If the app fails or is closed, your agents carry on as normal.

## Learn more

- [Forking and sharing sessions](docs/sharing.md)
- [Design notes](docs/design.md): how it works, and why
- [Changelog](CHANGELOG.md)

Found a bug or have an idea? [Open an issue](https://github.com/alper50/vibeScroll/issues).

## License

[MIT](LICENSE). Third-party code and sounds are credited in [NOTICE.md](NOTICE.md).
