# Find past calls

[Home](../README.md) · [Mac guide](guide.md) · [Windows guide](windows.md)

## A quick call without a project

For a one-off conversation, leave the project empty. If you only need a transcript, keep
it in the recording folder. To find the call later alongside other meetings, approve a
note in the vault inbox or the Notion meetings database. No new project is required.

**Recording a call, drafting a note and publishing it are separate steps.** The original
recording folder holds the local media and, once transcribed, `transcript.md`. The
stable Mac app uses the recording location in [its settings](guide.md#where-your-files-are).
Desktop defaults to **Videos → Notchscribe Desktop** on Windows and
`~/Movies/Notchscribe Desktop/` on Mac. Check **Settings → Recording** for overrides.
On Desktop, choosing the recording folder as the destination saves `note.md` there.
Notchscribe does not sync these folders across devices.

## Obsidian and Markdown

After approval you get a dated note and a separate transcript linked in both directions.
Desktop can reuse the folder of a recurring meeting or suggest a matching project. Check
the destination in the draft. For unmatched calls, **Settings → Notes → No project**
sets the inbox, typically `Meetings inbox` or `Inbox riunioni`. Here is one possible layout.

```text
Meetings inbox/
  2026-12-29 - Quick sync.md
  00_Transcriptions/
    2026-12-29 - Quick sync (transcript).md
Atlas/
  Notes/
    2026-12-30 - Release planning.md
  00_Transcriptions/
    2026-12-30 - Release planning (transcript).md
```

New Desktop projects can use the layout shown for Atlas. Existing projects keep their
folder structure. The project map helps choose where to save a note. Meeting history
lives in the files themselves.

Notes include properties such as date, participants, project and a link to the transcript
when available. **Notchscribe does not create an Obsidian `.base` file.** For a single
list, create an optional Base over the meeting notes and exclude `00_Transcriptions`
to avoid counting a call twice. Add a second view for notes without a project.
An assistant with vault access can read the original Markdown directly.

## Notion

Choose a database in **Settings → Notes**. Each approved meeting becomes a page in that
database. When a transcript is available, Notchscribe adds it as a child page. Check
the local recording folder if publishing the transcript fails. Use the existing Project
property where configured. A view filtered to an empty Project works as an inbox.

To answer a question about previous meetings, an assistant needs its own authorized
access to the database and pages. Ask it to filter by date and available properties,
read matching meeting pages, then open the relevant transcript for exact wording.
Connecting Notion to Notchscribe for saving does not give the assistant this access.

## What the assistant reads

- **Generate note in Desktop** sends the selected transcript text, marked moments and
  typed points to the chosen assistant. A preset can opt into automatic drafting.
  Drafting does not search the whole archive. Saving to an external destination still
  requires review.
- **Mac plugin** — [note](../plugin/notchscribe/skills/note/SKILL.md) works on a recording.
  The [tasks search helper](../plugin/notchscribe/skills/tasks/call.py) looks for dated
  Markdown notes with meeting properties. It can filter by date, person, project and
  words in the note. It returns the linked transcript when found. A phrase spoken only
  in the transcript needs a separate search of the transcript files.
- **Windows skills** — [note](https://github.com/frabatx/notchscribe/blob/f6c1af118b07c3ad4064ee3fb9fb69beddf4b5e2/src/desktop/skills/note/SKILL.md)
  reads a selected local meeting and [tasks](https://github.com/frabatx/notchscribe/blob/f6c1af118b07c3ad4064ee3fb9fb69beddf4b5e2/src/desktop/skills/tasks/SKILL.md)
  uses the local **Today** board. Neither provides automatic archive-wide Notion search.

Try this question with an assistant that already has access to your vault or Notion workspace.

> Check last week's meeting notes, including calls without a project. Did we agree on
> a release date? Verify the wording in the linked transcripts and cite the meeting,
> timestamp and source. If you cannot access a transcript, say so.
