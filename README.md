<div align="center">

<img src="docs/images/notch-sessions.png" alt="The vibeScroll notch opened on its Sessions page: a Claude session, its fork waiting for an answer, and an Antigravity session, each agent's quota beside the camera" width="600">

# vibeScroll

**Your AI coding agents, living in the MacBook notch.**

See who is working, who is waiting on you and how much quota is left — at a glance, beside the camera.
While they work, it hands you one short, true thing to read.

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Languages](https://img.shields.io/badge/languages-English%20%C2%B7%20T%C3%BCrk%C3%A7e-8A2BE2)

</div>

---

## Highlights

<table>
<tr>
<td width="50%" valign="top">

**Every agent at a glance.** A chip per agent beside the camera — its own app
icon and how many of its sessions are live. It turns orange the moment one is
waiting on you, and subagents are counted on the agent they belong to.

</td>
<td width="50%" valign="top">

<img src="docs/images/notch-agents.png" alt="Closed notch with Claude, Antigravity and Gemini chips; the Antigravity chip is orange because it is waiting" width="100%">

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Quota beside the camera.** Claude Code's session window and Antigravity's
model pools, each as its agent's icon inside a ring of how much is used — so
two percentages are never confused. A quota shows only while its agent works.

</td>
<td width="50%" valign="top">

<img src="docs/images/notch-closed.png" alt="Closed notch with a Claude quota chip at 62% and an Antigravity quota chip at 23%" width="100%">

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Hover to open.** Three pages drop out of the notch: **Sessions** (click a
row to jump to its window), **Card** and **Tasks**. Leave and it folds back;
click and it stays open.

</td>
<td width="50%" valign="top">

<img src="docs/images/notch-subagents.png" alt="Open notch on the Sessions page, with subagent counts on each row" width="100%">

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Something to read while you wait.** A true, one-glance fact about one of
twenty TV shows — from Breaking Bad and Dark to Medcezir and Behzat Ç. — paced
by what the agent is doing. It never takes focus and never opens by itself: a
dot on the notch says one is waiting.

</td>
<td width="50%" valign="top">

<img src="docs/images/notch-card.png" alt="Open notch on the Card page, showing a Breaking Bad card" width="100%">

</td>
</tr>
</table>

And the rest:

- **Fork a session** with one click: a copy of the conversation so far, opened beside the original, free to try something else. It costs no quota. Claude Code only.
- **Share a session** as a single file. A teammate drops it on their notch and carries on from where you were, in their own copy of the project — or runs the script inside if they do not have vibeScroll. See [Forking and sharing](#forking-and-sharing).
- **A task queue** that spends quota that would otherwise expire unused: each prompt runs in its own git worktree and branch, when the quota allows — and waits, saying why, when it does not. Nothing is ever pushed or merged.
- **Sounds** for a submitted prompt, a finished turn, an agent waiting and running out of quota — system sounds, bundled clips, or a folder of your own picked at random.
- **Never in the way.** The hook always exits 0, so a monitoring tool can never stall or block your agent.
- **English and Turkish**, following the Mac's language — interface and cards alike.

## Supported agents

**Claude Code** · **Codex** · **Gemini CLI** · **Cursor** · **Windsurf** ·
**Antigravity** · **Copilot** · **Kiro** · **Droid** · **Opencode** ·
**Grok Build** · **Pi**

Twelve agents, each through its own hook system, installed from **Settings → Integrations**.
Anything else can be wrapped: `vibescroll run -- <your command>`.

## Quick start

```bash
git clone https://github.com/alper50/vibeScroll.git
cd vibeScroll
./scripts/build-app.sh
open build/vibeScroll.app
```

The first launch opens **Settings**: install the hook for each agent you use
under **Integrations**, and that is it. Quota tracking for Claude Code and
Antigravity is off until you turn it on under **Quota**.

Requires macOS 13 or later and a MacBook with a camera notch. With no notched
display connected — the lid closed on an external monitor — vibeScroll moves to
the menu bar until the built-in display returns.

## Contents

[How it works](#how-it-works) ·
[Layout](#layout) ·
[Running it](#running-it) ·
[Subagents](#subagents) ·
[Sounds](#sounds) ·
[Quota](#quota) ·
[Task queue](#task-queue) ·
[Permissions](#permissions) ·
[The notch](#the-notch) ·
[Forking and sharing](#forking-and-sharing) ·
[Content](#content) ·
[Languages](#languages) ·
[Tuning what you see](#tuning-what-you-see) ·
[Not built yet](#not-built-yet) ·
[Attribution](#attribution)

## How it works

```
Agent (Claude Code / Codex / Cursor / …)
  │  runs the hook command it was configured with
  ▼
vibescroll hook --agent <kind>          ← same binary, CLI role. Always exits 0.
  │  decodes that agent's payload shape → AgentEvent (tool name + target)
  ▼
~/.vibescroll/vibescroll.sock           ← queued to disk if the app is closed
  ▼
AppDaemon  →  SessionStore  →  CategoryResolver  →  TopicCategory
                                                        │  (when: what the agent is doing)
                                   CardScheduler (dwell + cooldown gates)
                                                        │
                          ContentStore (cached catalogue, in the device's language)
                                                        │  (which: least recently shown, any show)
                                                        ▼
                                              the notch
```

Two rules the whole design follows:

- **The hook never blocks the agent.** It exits 0 on every path, including an
  unparseable payload. A non-zero exit is read by some agents as "deny this
  tool" or "keep working", so a monitoring hook that can fail closed is a bug.
- **Core logic reads no clock.** `SessionStore`, `CategoryResolver` and
  `CardScheduler` all take `now` as a parameter, which is why time-dependent
  behaviour (cooldowns, staleness, dwell) is directly testable.

## Layout

| Path | What |
| --- | --- |
| `Sources/VibeScrollCore/` | Pure logic: event decoding, state machine, category resolution, pacing. No AppKit, fully tested. |
| `Sources/App/` | The macOS app: daemon, notch, menu bar, settings — plus the `hook` and `run` CLI roles. |
| `Resources/Localization/` | The interface's string catalogue (English source, Turkish translations). |
| `Tests/` | Unit tests over the core (`swift test`). |

## Running it

```bash
./scripts/build-app.sh
open build/vibeScroll.app
```

Then open **Settings → Integrations** and install the hook for each agent you
use. The first launch opens this window by itself: a menu bar app that starts
with no visible result is a poor place to guess from.

The hook command points at the app bundle's binary by absolute path, so moving
the app disconnects every hook — silently, because the hook fails open and the
agent carries on exactly as before while vibeScroll goes blind. Each launch
checks where the installed hooks point and rewrites them if the binary they
name is gone. A path that still exists is left alone: that is a second copy the
hooks may be aimed at deliberately, and two installs rewriting each other on
every launch would be worse than the problem.

For an agent with no hook system, wrap it:

```bash
vibescroll run -- <your command>
```

## Subagents

Agents hand work to subagents now, often in the background: the session's own
turn ends — a `Stop`, exactly like finishing — while the subagents carry on,
and it wakes when they report back. Read naively that is a session that
finished, restarted by itself, and finished again: two "done" sounds for one
piece of work, the first of them false.

Events from inside a subagent carry its id (`agent_id` for Claude Code and
Codex, `subagent_id` or a parent conversation for Cursor) and are kept apart
from the session's own (`Subagents`). The session counts them: started,
heard from, stopped. When its own turn ends with subagents still out it stays
**working** and reads "Waiting on 3 subagents"; a subagent's tool call never
flips it back and forth. Once the last subagent is back the session is given 15
seconds to pick up again — Claude Code wakes within a few — and only if it does
not is it done, with one "done" sound. A subagent asking permission is waiting
on you, sound and all. A subagent not heard from for 15 minutes is assumed
gone, so a missed stop cannot hold a session open for ever.

The notch shows the subagents on the chip of the agent they belong to, beside
its session count (a branch symbol and a number — they are not more sessions),
so with Claude and Antigravity side by side each carries its own; and each row
in the session list shows its own. `SubagentStart` is a hook vibeScroll did not ask for before; installs
that predate it are topped up at launch, and a subagent from an older session is
still noticed at its first tool call.

Codex and Cursor used to map a subagent stopping to the session being done,
which sounded "done" mid-turn. Fixed with the rest.

A turn an API error ended arrives as `StopFailure`, not `Stop`, with the reason
in `error`. Without it a session that hit the limit was never seen to stop, and
its background subagents — dead at the limit, most of them without a word —
were counted as running for the full fifteen minutes. Now the limit ends the
session at once and takes its subagents with it, announced as the quota alert
rather than "done", and only once even though the transcript scan finds the
same limit again a moment later. Any other API error (overloaded, auth, …)
leaves the session waiting on you, since retrying is yours to do. A subagent
whose own turn fails is no longer counted.

## Sounds

Three alerts, set independently in Settings → General: one when an agent
finishes, one when it needs your input, one when you run out of quota. Each can
be silenced, set to any of the 14 sounds macOS ships, set to a sound bundled
with the app, or pointed at a file of your own. The defaults are all bundled and
distinct on purpose — Fart 1 when an agent finishes, Fart 3 when it needs input,
Fart 4 when quota runs out — so the three are tellable apart without looking.
They apply only until a sound is picked; a stored choice always wins. The
bundled set is the four farts, a lamb bleating ("Kuzu" in Turkish), three
Mario clips and thirteen Valorant voice lines, which the picker lists under
their own *Valorant sounds* heading — see NOTICE.md for where each came from.

Sounds that are yours to use but not the app's to ship — a game's jingle, a
friend's voice — go in `~/.vibescroll/sounds/library/` ("Open my sounds folder"
under the Sounds section). Every file there is offered for every alert under
**My sounds**, and stays on that Mac: nothing in it is ever bundled.

A fourth answers *you*: when you send a prompt it plays, by default, a clip
from a folder of your own (`~/.vibescroll/sounds/prompt/`, opened from the
folder button beside it) — a different one each time and never the same one
twice in a row, the way a game unit answers each order with one of several
lines. Record yourself saying "Yaparım!" and drop it in; that is the point.
An empty folder is silence.

All four rows offer the same sources: *Random from my folder*, the macOS set,
the bundled sounds, the Valorant lines, **My sounds**, or a file picked with
*Choose…*. Each event has its own folder for the random choice —
`prompt/`, `done/`, `waiting/` and `quota/` under `~/.vibescroll/sounds/` — so
two random alerts still sound different from each other; each row's folder
button opens its own. (A system text-to-speech voice was tried first and
dropped: it sounded like a screen reader, which is neither convincing nor
funny.) Prompts the task queue sends itself
are not acknowledged. Recognising a prompt is `PromptSubmit`, per agent:
`UserPromptSubmit` for Claude Code, Codex and Droid, `beforeSubmitPrompt` for
Cursor, `BeforeAgent` for Gemini, and so on.

vibeScroll plays these itself rather than attaching them to the notification.
That means they are heard even with notifications turned off, and the app owns
the choice — but it also means they ignore Focus. The notification banners are
sent deliberately silent so nothing is ever announced twice.

Four sounds are bundled, cut from one CC0 recording on Wikimedia Commons (see
[NOTICE.md](NOTICE.md)). `build-app.sh` copies them into the bundle, where
`NSSound(named:)` finds them alongside the system set — the same call resolves
both, which is the whole integration.

CC0 specifically, not merely "free": on Freesound and Commons alike the licence
varies per file, and trimming one changes nothing about it — a third of a second
of a CC BY-SA recording is still CC BY-SA, still share-alike, still a question
to answer about an asset compiled into an application. Filtering by licence
first is what avoids that; editing afterwards is not.
`scripts/make-sounds.py` records the source, the licence and the exact windows
kept, so the assets can be rebuilt rather than merely trusted.

A burst is merged into one sound (`SoundGate`). Four agents finishing
together should be one chime, not four overlapping ones — but a burst is never
allowed to swallow something more important: an agent that starts waiting on
you a moment after another finished is held to the end of a one-second window
and played then. Within the window only the most important sound is kept
(waiting, then quota, then done). The old rule dropped everything for two
seconds after any sound, and across a busy afternoon that read as alerts going
missing.

The *done* sound waits only for the question check — the last 128 KB of the
transcript, no lock — and not for the turn's token count, which can be a scan
of the whole file after a relaunch. Hook events and that check run at
user-initiated priority, so on a Mac left running for hours App Nap does not
defer them along with the rest of a background app.

## Quota

There are two ways to learn you have run out, and they answer different
questions.

**Reactive, always on.** Claude Code records API failures in its transcript —
the same file already read for token counts, so this costs one extra check per
scan and no new permissions:

```json
{"type":"system","subtype":"api_error","level":"error",
 "error":{"message":"429 {…\"type\":\"rate_limit_error\"…}"},
 "retryAttempt":10,"maxRetries":10,"retryInMs":39653}
```

The alert fires only on a rate limit, and only on the final attempt. Both
filters matter: a 529 `overloaded_error` means the provider is busy rather than
that your quota is gone, and a single stall produces up to ten records of which
nine resolve themselves. Announcing every one would be noise, and announcing an
overload as a quota failure would be wrong.

**Proactive, opt-in.** Settings → General → Quota reads the sign-in Claude Code
keeps in the Keychain and asks Anthropic how much of the plan is left, every
five minutes. It reports per window:

```
limits[0]  kind=session     percent=73  severity=normal   is_active=false
limits[1]  kind=weekly_all  percent=77  severity=warning  is_active=true
```

Severity comes from the provider, so no threshold is invented here; exhaustion
is keyed off `percent >= 100`, which cannot drift when they rename a label. An
unrecognised severity is treated as unknown rather than critical, so a field
added later cannot trigger false alarms.

**Antigravity, opt-in too.** Settings → General → Quota also has *Track
Antigravity quota*. Antigravity's editor asks its own language server — on
this Mac — how much of each model's quota is left; this asks the same server,
on `127.0.0.1`, with the per-run token Antigravity writes for its editor in
`~/.gemini/antigravity/daemon/`. Models share pools (every Gemini model one,
the Claude models Antigravity offers another), so the reading is one window
per pool, named after the family in it. The notch shows the tightest; the
tooltip, Settings and the session list show the rest. The response also
carries the account's name and email; they are never read. With Antigravity
closed there is no server, and the chip leaves rather than going stale. It is
an internal interface, so an update can stop it.

The Claude probe is off by default and, with the Antigravity one, is the only
part of vibeScroll that reads a credential or contacts a provider. It is read-only — the token is never written
back or refreshed — but the endpoint is not a published API and the request
identifies itself as Claude Code, so it can stop working without notice. That
trade is stated in the Settings footer too, so it can be judged without reading
the source.

## Task queue

A rate-limit window that expires unused is gone. Settings → Tasks holds a list
of prompts to spend one on.

Each task runs in its own git worktree under `~/.vibescroll/worktrees/`, on a
`vibescroll/<slug>` branch cut from the project's HEAD. A worktree *is* a
branch, so nothing is given up: `git log`, `git diff main..vibescroll/<slug>`
and `cherry-pick` all work from the main repository. What is gained is that the
branch somebody left checked out is never touched — which matters because a
task can still be running when they come back. A clean run is committed; a
failed one is left as it fell, where the working tree shows how far it got.
Nothing is ever pushed or merged.

Deleting a task removes its checkout and its log, and the cleanup runs on git's
own terms rather than on invented rules. `git worktree remove` without
`--force` refuses a checkout holding uncommitted changes, so a failed run
cannot be swept away by accident — the row turns into an explicit *Delete
anyway*. `git branch -d` (never `-D`) refuses a branch holding unmerged
commits, so a finished task's work survives while the empty branch left by a
task that changed nothing is cleared. The bulk *Clean up finished* button never
forces: it reports what it kept back and why.

Two windows are spent for opposite reasons, so `TaskRunway` gates them
differently:

| Window | Why | Gate |
| --- | --- | --- |
| Session (5h) | Expires whether or not it was spent, so filling it is the point | A ceiling only, high enough to avoid walking into a rate limit |
| Weekly | The scarce one; filling every session window exhausts it by midweek | Pace — usage against how far through the week we are — plus a reserve held back until the remainder would expire anyway |

The pace rule is the whole idea. At 85% spent with 67% of the week gone, the
queue holds: that spending is running ahead of the clock and comes out of days
still to be worked. At 88% with three hours left, it runs: that quota is about
to expire regardless.

A task is written in parts rather than as one box: a short title (the list
entry, the branch name and the commit message), the instructions, and — worth
filling in — what "done" looks like. The finish line goes to the agent as its
own `## Done when` section, so it has something to test itself against instead
of stopping wherever it feels finished.

A task can **build on** an earlier one in the same project. It starts from that
task's branch rather than from HEAD, waits while that task is queued or
running, and is held — not started from HEAD, which would silently drop the
earlier step — if it fails; retrying the earlier task releases it. The agent is
told which task it continues from.

Every run leaves a **report** on its task, read by opening the row: the agent's
own summary, `BLOCKED.md` if it stopped and said why, the files it changed with
line counts (from history when committed, from the working tree when a failed
run was left as it fell), how long it took and the tokens it used — plus
buttons to open the worktree in the editor, show it in Finder, or open the
log. The summary used to go into a notification and nowhere else.

Only Claude Code has a verified headless invocation, so it is the only agent a
task launches today; `AgentLaunch` returns `nil` for the rest rather than
guessing at an invocation and spending a window on it. The isolation is plain
git, so nothing about it is Claude-specific.

**Not automatic yet.** Tasks run when you press *Run now*. The gate above is
computed and displayed but nothing acts on it — the mechanism is worth proving
with a person pressing the button before it is trusted to start work at 03:00.

## Permissions

Settings → Permissions answers the question a permission prompt leaves behind:
*did I just allow that for good?* It lists every permission Claude Code, Codex
and Cursor have saved to disk, in plain words, next to the file that holds it.

| Agent | Files read |
| --- | --- |
| Claude Code | managed policy, `~/.claude/settings.json`, and per project `.claude/settings.json` and `.claude/settings.local.json` — `allow` / `ask` / `deny` rules, `additionalDirectories`, `defaultMode` |
| Codex | `~/.codex/config.toml` (approval policy, sandbox, writable roots, trusted projects) and `rules/*.rules`, where "don't ask again" is written as `prefix_rule(...)` |
| Cursor | `permissions.json` (terminal and MCP allowlists) and the CLI's `cli-config.json` / `.cursor/cli.json` |

Projects are found four ways, because no one source has them all: the
projects Claude Code lists, its transcript folders traced back to real
directories, live sessions and queued tasks, and a bounded look under Desktop,
Documents and the usual code folders for any project carrying an agent folder.

Each entry gets a rough risk — high for any shell command, a whole interpreter,
the home folder, or a mode that never asks — and can be removed when it lives
in anything but a managed policy, which is an administrator's and shown
read-only. A file git tracks is removable too — it is usually your own
repository — but the confirmation says the change will be a modification to
commit, and once committed it reaches everyone with the repository. Removal
asks first, refuses if the file changed since it was read, and can be undone.
Picking a folder by hand scans it and the projects inside it, and always says
what it found, including nothing. Codex's `config.toml` is
shown but not rewritten.

Two things it deliberately does not claim to show. Approvals given "for this
session" live inside the running agent and end with it; nothing outside can see
them, and they need no removing. And folder access at the macOS level
(Desktop, Documents, Downloads) belongs to the editor or terminal, not the
agent — the screen links to that pane of System Settings instead.

## The notch

vibeScroll draws in one place: an island around the MacBook's camera notch.

- **Left of the camera** — a quota chip per provider with a reading: the
  agent's icon inside a ring of how much is used, then the percentage, so
  Claude's figure and Antigravity's are told apart at a glance.
- **Right of the camera** — a chip per agent with live sessions: its own app
  icon, read from the installed app (Claude, Antigravity, Cursor, …), or a
  two-letter monogram when it is command-line only, and how many of its
  sessions are live — so one Claude and one Antigravity read as one of each.
  A chip turns orange while one of its sessions is waiting. Past three agents
  the rest fold into "+N".

Either wing is as wide as what is in it, never a fixed slot with black to
spare, and a wing with nothing to show folds back into the notch — so there is
never black beside the camera saying nothing. A quota chip shows only while its
agent has a live session, beside that agent's chip on the other side:
Antigravity open but idle keeps its quota out of the notch. With nothing
running the island is the bare notch.

Hovering opens three pages — **Sessions**, **Card** and **Tasks** — and
leaving closes them; a click opens them and keeps them open until a click
elsewhere. Hovering always opens on **Sessions** — a glance is for the agents —
while a click lands on the card when one is waiting, and otherwise wherever you
left it. Opening grows the island mostly downward and a little sideways, on a
spring that overshoots slightly — the pop — with the pages already laid out
underneath and uncovered as it grows. Closing uses a spring that does not
bounce. Pages slide sideways, by tab or by dragging.

Cards do not unfold on their own. A dot appears on the outermost quota chip —
or on the first agent's icon when there is none — and on the card tab, and
stays until the card page is opened. Closing the island ends any browsing, so
automatic cards carry on.

The menu bar icon is hidden while the notch shows — the notch is already the
always-visible surface — and its menu opens on a right-click of the notch
instead. A notch hidden by hand returns when vibeScroll is opened again, or
when the next agent starts. With no notched display connected — the lid closed
on an external monitor — there is no island: the menu bar icon comes back and
is the way in until the built-in display returns. `CardController.syncPanel` is
the one place that decides which of the two is on screen.

Cost: the island is a black fill rather than a material, the closed island
redraws only when the quota or the agents change, and nothing in the open pages
exists while it is closed. The window is sized once for the largest the island
can become and never resized; only the shape animates. Everything outside the
shape is transparent and passes clicks through to the menu bar. *Hide in
full-screen apps* leaves `.fullScreenAuxiliary` off the window so the window
server keeps it off full-screen Spaces — nothing is polled and no private API
is read.

`vibescroll notch <dir>` draws the island in each state on the real notch and
writes PNGs — the screenshots in this README come from it. The flared-top
shape follows [claude-notch-tracker](https://github.com/stevemcqueenz/claude-notch-tracker)
and [pookify](https://github.com/eyadhammouda/pookify) (both MIT).

## Content

Cards come from a hosted catalogue. The app ships pointing at it, so there is
nothing to set up. How the app reads it:

- The client fetches `/v1/catalog` once at launch and every six hours, sending
  `If-None-Match` so an unchanged catalogue costs a 304 instead of a download.
- The request carries `Accept-Language` for the device's language (see
  *Languages*), and each language is cached to its own
  `~/.vibescroll/cache/catalog-<lang>.json`, so the app keeps showing cards
  with the server unreachable. A failed refresh is silent by design —
  yesterday's cards beat an empty surface.
- `CardCategory` is the content vocabulary. A card whose category the app does
  not know is skipped rather than failing the decode, so the app never has to
  ship in lockstep with content.
- `TopicCategory` is something else: what an agent is doing — reading,
  testing, version control — and it only decides when a card may appear. It
  never reaches the server, so the catalogue can be about anything.

## Languages

English and Turkish, for both the interface and the cards, chosen by the Mac:
System Settings → Language & Region, including the per-app override there.
There is no language setting in vibeScroll — one would only be a second place
for the two to disagree.

- **Cards.** `ContentLanguage.resolve` takes the first supported language from
  `Locale.preferredLanguages` — the same list AppKit picks the interface's
  `.lproj` from — and `ContentStore` sends it as `Accept-Language`. The server
  answers in that language and says so; the answer is cached under the language
  the server *actually* used, so a server without Turkish yet cannot leave an
  English catalogue filed as Turkish.
- **Interface.** `Resources/Localization/Localizable.xcstrings` is a standard
  String Catalog, editable in Xcode. Nobody maintains its keys by hand: the
  compiler finds every `String(localized:)` and SwiftUI literal, interpolations
  included, and `xcstringstool` merges them in.

  ```bash
  ./scripts/sync-strings.sh     # after changing any user-facing text
  python3 scripts/check-strings.py
  ```

  The check fails on an untranslated string and on a translation whose format
  specifiers do not match the source — a `%@` where the code passes a number
  reads garbage at runtime. `build-app.sh` compiles the catalogue into
  `en.lproj` / `tr.lproj`; without Xcode's `xcstringstool` it still builds, in
  English.

A few things are deliberately left alone: show titles (proper nouns, shipped
under the same name in both languages — except Money Heist, which Turkey knows
as La Casa de Papel, and Muhteşem Yüzyıl, which abroad is Magnificent Century), agent and brand names, CLI usage text, task logs, and the
instructions appended to queued prompts — those are read by a model, not a
person.

A string that reads the same in English but not in Turkish gets its own key.
Topic names are `topic.*` for that reason: "Testing" is a noun on a topic
("Test") and a verb in the activity line ("Test ediliyor").

## Tuning what you see

Settings → General has three pacing presets. They set four coupled numbers that
only make sense together:

| Preset | Dwell | Global gap | Same-activity gap |
| --- | --- | --- | --- |
| Calm | 15s | 5 min | 1 hr |
| Normal | 8s | 90s | 15 min |
| Eager | 4s | 30s | 5 min |

*Dwell* is how long an agent must stay on one kind of work before it counts —
it is what stops the card strobing while an agent fires tool calls several
times a second. The same-activity gap belongs to the work, not the show: an
hour of debugging is one card per gap, whichever show it came from.

A card stays until you dismiss it with the **×**. The **›** button appears once
the text has finished writing, and advances to
the next one: unseen material in the current show first, then other shows,
and once you have seen everything it cycles the oldest card rather than going
inert. The show badge in the card's header opens a picker for jumping to a
show directly. Browsing suppresses automatic cards until you dismiss — pressing Next
means you are reading, and the surface should not replace itself under you.
Cards you browse to count as seen, so they will not resurface on their own.

What has been read survives a relaunch: when each card was last shown is kept
in the user defaults (pruned after 90 days), so quitting and reopening carries
on through the catalogue instead of opening on the card you read ten minutes
ago. Among cards not yet seen, the show seen longest ago goes next, so shows
alternate; within a show the order is shuffled once per install — stable, but
not alphabetical.

Card text is revealed character by character, locally — there is no streaming
involved, just a timed reveal. Click the card to skip to the end, and the effect
is disabled entirely when the system asks for reduced motion.

The card page is as tall as the card's text, between 120pt and 200pt. It is sized
once, when the card arrives, by laying the card's own view out off screen with
the finished text (`CardMeasure`) — so it never grows while the text is still
writing, and the measurement cannot drift from what is drawn. A fixed 200pt
used to leave the average card about a quarter empty.

The **Sessions** page (and *Show all sessions* in the menu) lists every live
session: a status dot, the agent, the project, the session's own name, tokens
burned, and how long it has been in that state. The page grows with the number
of sessions, capped so the island never takes over the screen.

Click a session's name to rename it. For Claude Code and Antigravity the name
is changed where it is kept, so their own windows show the new one too.

Sessions that have ended stay below the live ones, dimmed, for a day — up to
eight of them, across restarts — and clicking a Claude Code one picks it up
again. Sessions archived in the Claude Code extension's history are left out.

Clicking a session opens the window it is running in. How precisely that lands
depends on the host, and the row only becomes clickable when it can do
something:

| Host | Where the click lands |
| --- | --- |
| Terminal.app, iTerm2 | The exact window **and tab** (both publish a per-tab tty over AppleScript) |
| Warp | The exact pane, via `WARP_FOCUS_URL` |
| VS Code, Cursor, Windsurf | The **window** holding that project — these expose no API for selecting a terminal tab. A Claude Code session in the extension's own tab opens **exactly** |
| Anything else | The app is brought to the front |

For the editors, the click opens the session's *workspace* — the folder it
started in, recovered from where Claude Code files the transcript — rather than
the agent's current directory, which wanders the moment it `cd`s into a
subfolder. The link also carries `windowId=_blank`. Without it, an editor
handed a folder no window has open loads it into the last active window,
reloading that window and closing whatever agent session was running there; a
click meant to find one session could end another. With it, an open folder is
still simply focused, and anything else gets a window of its own.

Token counts come from the agent's own transcript and are read incrementally
from a stored byte offset, so repeated scans never double-count. Only Claude
Code and Codex write a transcript we can read; the other ten agents show no
count at all rather than a misleading zero. A session that was already running
when the app starts banks its whole history on the first scan, which is what
makes the figure a session total rather than "since launch".

Cost is accumulated alongside but deliberately not displayed. `ModelPricing`
matches model families by substring against hardcoded per-million rates, and on
a cache-heavy Claude Code session it produced $213 for a single conversation —
a number that is both unverified and meaningless to anyone on a subscription
plan, who pays a flat fee regardless. It stays in the data for a future view
that can explain it; it does not go on a card.

For an agent running as an IDE extension there is no `TERM_PROGRAM` and no tty
at all, so the host is identified by `__CFBundleIdentifier`, which Launch
Services sets on GUI-started processes and children inherit.

## Forking and sharing

Both are on every Claude Code row in the session list. Both leave the original
alone, even in the middle of an answer.

**Fork** copies the conversation under a new id and opens the copy where the
original lives: a tab in the editor, or a new terminal tab. Claude Code makes
the copy itself, without asking the model anything, so it is instant and uses no
quota. Which session came from which is kept in `~/.vibescroll/forks.jsonl`.

**Share** packs a fork into one zip and opens the macOS share menu, with *Show
in Finder* for anything that is not in it. At the other end:

- **With vibeScroll** — drop the zip on the notch, or press the import button
  beside the gear. It looks for the project by its git remote, among the folders
  Claude Code has been used in, and asks for the folder if it finds none, or
  more than one. The session then opens in the editor, or in Terminal if no
  editor has the extension.
- **Without it** — unzip, then run the script from the project's folder:

  ```bash
  sh ~/Downloads/vibescroll-<name>/import.sh
  ```

Either way the session becomes a new one belonging to whoever took it in, on
their own account and quota. Claude Code has to be installed and signed in.

What to know before sharing one:

- **It is the whole conversation**, and that includes what Claude read and ran:
  file contents, command output, paths, and your account's email address.
  Nothing is scanned or removed, except a password or token in the git remote.
  Share it the way you would share the project itself.
- **Take in sessions only from people you trust.** What is in the history is
  what Claude goes on from.
- **The code does not travel**, only the conversation. The commit is recorded,
  and you are told when yours is a different one.
- **A long session starts at its last summary.** Once Claude Code has compacted
  a conversation, a fork carries the summary and everything after it, not the
  messages before.

## Not built yet

Tracked here so the absences are choices on record rather than things nobody
noticed. Roughly in the order they are worth doing:

| Gap | Why it matters |
| --- | --- |
| **Agent icons in the session list** | Rows read as text labels today. Brand marks would make a six-session list scannable at a glance. |
| **Session history** | Ended sessions stay in the list for a day and are then forgotten. There is no record of what you worked on last week, and it cannot be backfilled — the data you do not record today is gone. |
| **Sharing by link** | Sharing is a file today. A link needs a server to hold the session, and with it encryption, expiry and deletion. |
| **Per-project usage totals** | Tokens are counted per session and then discarded. Rolled up per project and per day they would answer "where did this week go", which nothing else can. |
| **Auto-update** | Deferred on purpose: it needs a distribution story first — Developer ID signing, notarization and somewhere to host an appcast. Premature before there is anything to update from. |
| **More languages** | English and Turkish today. A language is two lists — `ContentLanguage` and `CFBundleLocalizations` — plus its translations and its cards. |

Deliberately **not** planned:

- **The approval gate.** AgentPet can hold a `PreToolUse` hook's socket open and
  block the tool call until you allow or deny it from the UI. It is clever, and
  it puts this app on the critical path of every gated tool call — a bug there
  stalls your agent. A monitoring tool should not be able to do that.
- **Cloud sync, leaderboards, the tamagotchi economy, the pet gallery.** Out of
  scope, and the gallery's art carries licence questions this project has no
  reason to inherit.

## Attribution

The event pipeline is derived from [AgentPet](https://github.com/ntd4996/agentpet)
(MIT). See [NOTICE.md](NOTICE.md) for exactly what was taken, what is new, and
what was deliberately left behind.
