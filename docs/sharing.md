# Forking and sharing sessions

<img src="images/notch-sessions.png" alt="Session list with a session, its fork, and the fork and share buttons" width="520">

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
