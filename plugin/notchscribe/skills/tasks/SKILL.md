---
name: tasks
description: "Manages the task board of the notchscribe app (Backlog.md format) with the command notchscribe-engine tasks: add, postpone, close with the reason, list, clean up the board with the evidence found in calls, sessions and commits. Trigger on (in any language): I have to do X, I must X by Y, new task, add a task, reminder, remind me, due date, deadline, postpone, done X, I finished X, completed X, mark as done, what do I have to do, due today, due this week, board, tasks, what am I waiting for from, clean up the board, what can I close, close the tasks, remove the done tasks, old tasks, duplicates, I talked about it with, we cleared it up, no longer needed. It also starts by itself: when something to do or a deadline comes up in a conversation, and when a piece of work is done (commit, merge, release, document or message sent) to offer to close the matching task."
---

# Task board

The tasks live on the **board** of the notchscribe app: a folder in the Backlog.md format (one file per task), with
four columns: To Do · In Progress · Waiting · Done. The user sees it in the app (the panel's Today section, the Board
window, the widget). Notes stay notes: the tasks go here.

`notchscribe-engine settings --json` tells who the user is (`name`) and where the board is (`tasks`); the project map
is `00 - Projects and people map.md` in the notes folder (`notes`), `00 - Mappa progetti e persone.md` in the notes set
up in Italian. (An older engine has the command `impostazioni` and prints the Italian keys `nome`, `compiti`, `note`.)

**Always work with the command, never editing the files by hand. Nothing gets closed without the user's yes.**
Closing means moving to Done: **never delete the tasks' files.**

```bash
notchscribe-engine tasks                          # the open ones, column by column (with the late ones)
notchscribe-engine tasks --mine                   # only the user's
notchscribe-engine tasks --for "Elio Rossi"      # what you are waiting for from a person
notchscribe-engine tasks --project alfa           # by project (tag or name in the map)
notchscribe-engine tasks --all                    # the done ones too
notchscribe-engine tasks --status "To Do,In Progress"
notchscribe-engine tasks --json [--project alfa] [--for "Name"] [--status "..."]   # for agents
notchscribe-engine tasks --add "Title" --for "First Last" --project alfa --due 2026-12-05 \
    --priority high --status Waiting --note "<path of the note>" --description "context"
notchscribe-engine tasks --move TASK-3 "In Progress"
notchscribe-engine tasks --move TASK-3 --due 2026-12-12              # postpone: same column, new date
notchscribe-engine tasks --done TASK-3 --reason "cleared up in the call of 19/11 with Elio" --note "<the call's note>"
notchscribe-engine tasks --import-todo "<note>" [--for "Name"]       # a note's open "- [ ]", all together
```

The columns are English (To Do, In Progress, Waiting, Done); the command also accepts the Italian ones of the boards
made before (Da fare, In corso, Aspetto da altri, Fatto). `--json` gives for each task `id`, `title`, `status`,
`assignees`, `labels`, `created`, `updated`, `due`, `priority`, `notes` (the notes it comes from), `links` and
`description`. The reason of `--done` ends up at the bottom of the description ("Closed on 21/11/2026: …", "Chiuso il
21/11/2026: …" with the notes in Italian) and shows in the task's card in the app; `--note` adds the note in which it
was closed to the references.

## Rules

- **Project** = the tag of the project map (the `- tag:` line of each project, `- etichetta:` in the Italian maps);
  the command accepts the name too. If the project is not clear, no tag.
- **For whom**: by default the user (no `--for`). If the task is someone else's ("Elio has to send me…"),
  `--for "Elio Rossi"` and `--status Waiting`: it is something to chase. Full names, as in the map.
- **Due date** always absolute `YYYY-MM-DD`; **priority** `high` / `medium` / `low` only if said or obvious.
- **Title** short, starting with the verb ("Send Elio the data schema"); the details in `--description`. Titles,
  descriptions and reasons are written in the notes' language, the one `language` of `notchscribe-engine settings
  --json` gives: `en` English, `it` Italian (no `language` at all: Italian, as the boards made before). The command
  writes its own words in that language too ("Closed on 21/11/2026: …", "Chiuso il 21/11/2026: …").
- **From a call**: `--note` with the note's path, so the task leads to the call.
- Never add without confirmation when the thing is inferred from the conversation.
- **Before writing, the task must be complete**: (1) a concrete action, from which it is clear when it is done
  ("sort out Elio's thing" is not); (2) for whom; (3) the project, if it is work; (4) by when, or "no date" said by
  the user. What can be inferred is not asked: the person from "Elio has to…", the project from the map (people and
  keywords), the date from "by Friday". If something that can't be inferred is missing, **ask before writing**: a
  single message, at most three short questions, each with your proposal in brackets so that "ok" is enough as an
  answer (e.g. "By when? (I'd say Friday 5/12)"). If the task is already complete, just add it.

## Relative dates

Always convert to `YYYY-MM-DD` starting from today's date: "today"; "tomorrow" (+1); "the day after tomorrow" (+2);
"by Friday", "this week" (Friday of this week); "next week" (next Monday); "in X days" (+X); "end of the month" (last
day of the month); "weekend" (Sunday); a day ("Tuesday") = the next one with that name.

## What to do

1. **Add** ("I have to do X by Y", "remind me to X", "Elio has to send me Z"): one `--add`, then a confirmation
   line: "Added TASK-14: X. Project: Project Alfa. Due: 05/12."
2. **Done** ("I finished X"): find the task with `tasks` (or `--all`), then `--done TASK-n` with a short `--reason`.
   Here the yes is the user's own sentence; if several tasks look alike, ask which one.
3. **List** ("what do I have to do", "due today", "what am I waiting for from Elio"): `--mine` or `--for`; at most
   10 lines, first the late ones and the ones due today, then the rest. Remind them there is the Board in the app.
4. **Recognize in conversation**: if the user says something that is clearly a task, offer it in one line
   "💡 Shall I put it on the board? `<title>` (for, project, due)" and add it only if they confirm.
5. **`- [ ]` checkboxes scattered in the notes** ("scattered tasks", "consolidate the tasks"): look for them with
   `grep -rn "^- \[ \]"` in the notes folder (leaving out the archived notes), show them by note and for each ask:
   ignore, bring to the board (`--add` with `--note` to the note they come from) or leave as it is. For all those of a
   note together, `--import-todo`. Don't edit the notes without asking.
6. **Close when a piece of work is done** (in every session). When a piece of work is finished (commit or merge,
   release, document or message sent, analysis delivered) or the user says something is cleared up ("I talked about
   it with Elio", "no longer needed"):
   - look at the open ones with `notchscribe-engine tasks --json` (with `--project` if it is clear);
   - if one or two tasks are **clearly** completed by that work, end the answer with one line:
     "✅ Shall I close TASK-206 “Send Elio the example”? Reason: example sent to Elio today.";
   - close only after the yes, with `--done TASK-n --reason "…"` (plus `--note` if the work comes from a call);
   - if nothing clearly matches, **say nothing**. One proposal per task per session: if they say no, don't offer it
     again.
   The app's package also installs a hook that, as soon as the session works in a project of the map (files written
   or commits in its folders), hands you that project's open tasks and this rule by itself: no need to look for them
   again. And every evening the app checks the day by itself (calls, sessions, commits) and offers the closings at
   the top of the Board: you take care of this session's work.
7. **Board cleanup** ("clean up the board", "what can I close"): below.

## Board cleanup

The tasks come almost all from the calls, but nobody takes them away when they get done or are cleared up in the
next call. The cleanup looks at what happened after each task was born and **offers** what to close, with the
evidence next to it. It closes nothing by itself.

The scripts `call.py`, `sessions.py` and `evidence.py` are in the same folder as this file: run them with that folder's
full path. They only read; they take the notes folder from `notchscribe-engine settings` (or from `--notes`). Dates
and times are in the Mac's local time; `--from` also takes a moment (`--from "2026-11-10 19:05"`: from then on).

```bash
notchscribe-engine tasks --json --project alfa --status "To Do,In Progress"   # the tasks, with created, notes, description
python3 call.py --from 2026-11-10 --project alfa                  # the calls: date, people, note, transcript
python3 call.py --from 2026-11-10 --project alfa --search "budget,demo" --text   # also Summary, Conclusions, Action items
python3 call.py --from 2026-11-10 --person "Elio Rossi"          # the calls with a person
python3 sessions.py --from 2026-11-10 --project alfa [--search "budget,demo"]     # work with Claude and Codex, commits, outcomes
git -C <repository> log --since=2026-11-10 --all --no-merges --format="%ad %h %s" --date=short
python3 evidence.py --from 2026-11-10 [--to 2026-11-15]          # all together: calls and documents, sessions, the map's commits
```

1. **What to look at.** `tasks --json`; if the user names a project, a person or a column, only those. At most 40
   tasks per round: if there are more, one project at a time (first the one with more late tasks), and inside the
   project first "To Do" and "In Progress", then "Waiting"; say so in one line. The period goes from the oldest
   `created` among those examined (at most 6 weeks back) to today.
2. **The evidence**, from the cheapest. Compare each task with what happened **from its call of origin on** (the note
   in `notes`, with its time), not from `created`: a clarification can come an hour later, in the next call, before
   the task was written.
   - **Calls**: first the list of `call.py`, then `--text` only with `--search` (words of the task's title) or on a
     precise day. For "Waiting" also `--person`. For a precise point search with `grep` in the transcript (the
     `transcript:` line of the list): don't read it all.
   - **Sessions** with Claude and Codex: `sessions.py --project` (folders, keywords and people of the map) and
     `--search` with the task's words. A project's sessions may run in other projects' folders: what counts is what is
     inside.
   - **Commits**: the repositories of the map's `- code:` lines, plus the working folders that show up in the
     project's sessions. If the repository has a remote, first `git fetch` (it doesn't touch the files). For a folder
     without git: the files' dates (`find <folder> -newermt 2026-11-10 -type f`).
   - **The board itself**: duplicates and tasks overtaken by a more recent one.
   If your environment allows sub-agents, you can give a project to each (read only), with the JSON of its tasks and
   these commands; then you merge the proposals.
3. **Sort** each task into only one of these groups:
   - **Done**: there is evidence (a commit, a file, a session, a call that takes it as concluded, a delivery sent).
     For the user's tasks the summary of a call alone is not enough, because it sometimes says more than what
     happened: confirm with the transcript, a commit, a file or a session. A task tied to a past moment ("attend the
     demo of 19/11") is done if that moment turns out to have taken place;
   - **Cleared up or overtaken**: in a later call the question was solved, or decided otherwise, or found no longer
     needed;
   - **Duplicate**: two tasks say the same thing (same project and person). Leave open the most recent or the most
     precise one and close the other with "duplicate of TASK-n"; if the one you close has a due date or a detail more,
     say so;
   - **Stuck**: no trace for more than 14 days and due date past or missing. Don't offer to close it: ask whether to
     keep it, close it or postpone it;
   - everything else stays as it is and is not listed.
   **Mentioned doesn't mean done**: it has to turn out concluded or decided. When in doubt don't offer to close it; if
   little is missing (done but not sent, half evidence), put it in a separate "almost closed" line with what is
   missing.
4. **Offer** with one numbered list running on, in the groups Done, Cleared up or overtaken, Duplicates, Stuck (empty
   groups are not shown). One line per task: `N. TASK-x · short title — evidence (source, date)`, for example
   `3. TASK-223 · Demo rehearsal with Giulia — done, in the call of 19/11 Giulia shows it to the client (call 19/11)`.
   At most 40 lines at a time, then ask whether to go on. At the bottom: "Tell me which ones to close (for example
   "all but 4 and 9" or "only the done ones"). For the stuck ones: leave, close or postpone to a date."
5. **Apply** only what the user confirms: `--done TASK-x --reason "…"` (with `--note` to the call that is the
   evidence), `--move TASK-x --due YYYY-MM-DD` for the postponements. The reason says what and where, briefly: "done:
   commit of 20/11 in the project's repository", "cleared up in the call of 19/11 with Elio", "duplicate of TASK-262",
   "overtaken: decided not to do it in the call of 17/11".
6. **Summary** in one line: "Closed 18 tasks (12 done, 4 cleared up, 2 duplicates), 3 postponed. Open now: 220."

## Answers

Short, only the result: "Added TASK-14: …", "✅ TASK-3 closed: … (reason)", lists with id, title, person, due date.
No long dashes in the titles; answer in the user's language.
