# Find past calls

[Home](../README.md) · [Mac guide](guide.md) · [Windows guide](windows.md)

The archive views and `meetings` skill are available in [Desktop 1.2.0](../README.md#install).
The original Mac app and earlier Windows builds have [different search options](https://github.com/frabatx/notchscribe/blob/da0984a3f158f3230627c8877d16a1014444ecd4/docs/meeting-archive.md).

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

Open **Settings → Setup guide** or **Settings → Notes** in Desktop. In the vault,
**Find Bases** lists existing Base filenames, including those in subfolders.
**Automatic** recognizes names such as `Calls.base`, `00 - Call.base` and
`Riunioni.base`. On the first approved save it creates `Calls.base` at the vault
root only if it finds no matching call list. To create it sooner, save the vault,
reopen Notes and choose **Create Calls.base**.

Choose a specific existing Base to keep its filters or **No Base** to disable automatic
creation in Desktop. Both choices keep existing files untouched. An existing Base shows
only what its own filters include. Search reads the Markdown files independently. Open
the Base in Obsidian with the Bases core plugin enabled.

- **All calls** lists call notes by date with people, project and transcript.
- **By project** groups the same notes by project.
- **No project** includes calls with an empty project field, wherever you saved them.

The Base reads the original notes. Older English and Italian transcript properties
work without a migration. The index skips `00_Transcriptions` to avoid counting the
same call twice. New local notes saved without a transcript carry a
`notchscribe: meeting` property. A plain Markdown folder keeps its relative links
and gets no Base. Search works independently of the Base.

## Notion

In **Settings → Notes**, choose your existing calls database. Each approved meeting
becomes a page. When a transcript is available, Notchscribe adds it as a child page.
Check the local recording folder if publishing the transcript fails.

Use **Check properties** first. The views need a **Project** or **Progetto** property
of type select, multi-select, relation or text. If needed, review the missing properties
and use **Add missing properties**. Confirm **Create call views** to add the same three
views as in Obsidian. Existing views with those names on this data source are preserved.
If setup stops partway through, rerun it to create the missing views. This action does
not create a database or move any pages. Use a dedicated calls database because the
views include all its entries.

To answer a question about previous meetings, an assistant needs its own authorized
access to the database and pages. Ask it to filter by date and available properties,
read matching meeting pages, then open the relevant transcript for exact wording.
Connecting Notion to Notchscribe for saving does not give the assistant this access.

## Ask about a past call

In the [Desktop setup guide](../src/desktop/app/README.md#first-launch-on-mac-and-windows),
choose your assistants and confirm **Install selected**. You can also use
**Settings → Skills → Install / update** for one assistant. Start a new
session with the [meetings skill](../plugin/notchscribe/skills/meetings/SKILL.md)
from plugin 1.1.11. The **note** skill drafts a note from a recording and **tasks**
works with the task board. The new **meetings** skill looks for evidence in saved calls.

For Obsidian and Markdown, the helper reads the configured directory on demand. It
recognizes notes by their transcript property or meeting marker. It filters by calendar
date, project or participant, then searches the title and note text. For exact wording
it can also check linked, timestamped transcripts. No extra index, server or model is
required. It skips hidden files, symbolic links and files over 8 MiB. A partial search
or missing transcript should be reported. Only trust a timestamp if the source contains it.

For Notion the agent queries the selected data source with its own access, reads the
matching pages and opens their transcript children as needed. The app does not give
the agent its integration key. Content read by an assistant is subject to that
assistant's data settings. Grant access only to the material it should use.

Try this question with an assistant that already has access to your vault or Notion workspace.

> Check last week's meeting notes, including calls without a project. Did we agree on
> a release date? Verify the wording in the linked transcripts and cite the meeting,
> timestamp and source. If you cannot access a transcript, say so.
