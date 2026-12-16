---
name: note
description: "Transcribes a recording or a video of a call locally with notchscribe-engine and writes the meeting's note (summary, positions, conclusions, tasks, screenshots), then links it to its transcript. Also applies when the notchscribe app asks for the note's draft. Trigger on (in any language): make the call's note, note from the recording, meeting note, transcribe this recording, transcribe the video, write up the call, write up the meeting, analyze the call's video, notes from the video, update the note from the video."
---

# Call note

From a recording (made with the notchscribe app, or any video or audio) to a tidy meeting note, with its transcript
linked. The heavy work is done by `notchscribe-engine`, all on the Mac: you read, choose and write.

## First of all: the settings

`notchscribe-engine settings --json` gives `name` (the recorder), `recordings`, `notes` (the notes folder),
`notesWithoutProject`, `images`, `tasks`, `destination` and `language`; `notesWithoutProject` and `images` are paths
inside the notes folder. Always use these values: don't guess names and folders. (An older engine has the command
`impostazioni` instead of `settings` and prints the Italian keys: `nome`, `registrazioni`, `note`, `noteSenzaProgetto`,
`immagini`, `compiti`, `destinazione`, `lingua`.)

**The note's language.** Write the note in the language the app's prompt asks for; otherwise in the one `language`
gives: `en` English, `it` Italian (no `language` at all: Italian, as the notes written before). Everything a person
reads in the note is in that language: the text, the section titles, the task titles. The section titles:

| English | Italian |
|---|---|
| Participants | Partecipanti |
| Summary | Riassunto |
| Points of attention | Punti di attenzione |
| Marked moments | Momenti segnati |
| Positions | Posizioni |
| Conclusions | Conclusioni |
| Action items | Action item |
| Key points | Punti chiave |
| References | Riferimenti |

**The format depends on `destination`.**
- `obsidian`: the notes folder is an Obsidian vault. Links `[[Note name]]`, pictures `![[name.jpg]]` (Obsidian finds
  them by name, wherever they are), YAML properties at the top of the note, read by its views.
- `cartella`: plain Markdown, to open with any editor. Normal links with the path relative to the note
  (`[Name](<../Folder/Note name.md>)`, between `< >` when the path has spaces or brackets), pictures
  `![description](<../../attachments/Project/name.jpg>)`, YAML properties at the top as above.
- `notion`: the notes are pages of a Notion database and **only the app writes them** (with its integration). Instead
  of the folder there is the project, a property of the page; the transcript is a page inside the note. Nothing is
  written to Notion by hand: for a recording use the app (its menu item to process a recording again, or the link
  `notchscribe://bozza?cartella=…`); `notes`, if there, stays a folder to read for context.

The rest (structure, where the note goes, tasks) holds for all of them. **The draft the app asks for is always in
Obsidian's style**, whatever the destination: when the user saves it, the app converts it by itself.

## When the app asks for the note

The app's prompt already gives everything: transcript, screenshots, notes folder, projects with their folders, folder
for the notes without a project, pictures, sprints, the language, which files to write. The recording is already
transcribed: skip step 1. Where the prompt and this skill say different things, the prompt wins. Write only the files
it asks for (in the recording's folder), nothing in the notes folder, and don't run `notchscribe-engine note` nor
`tasks --add`: saving, transcript, properties and tasks are done by the app when the user approves.

## 1. Transcribe

If the user doesn't say which recording, look for the latest one in the `recordings` folder: the newest by
modification time among the folders recorded by the app (named by date, `2026-11-19 10-30-00`, with `meeting.json`,
`mic.m4a`, `call.m4a`: a dated folder without `meeting.json` is not a recording) and the loose video or audio files:

```bash
find "<recordings>" -mindepth 1 -maxdepth 1 \( \( -type d -name "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*" \
    -exec test -f "{}/meeting.json" \; \) -o \( -type f \( -iname "*.mov" -o -iname "*.mp4" -o -iname "*.mkv" \
    -o -iname "*.m4a" -o -iname "*.wav" \) \) \) -exec ls -dt {} + | head -1
notchscribe-engine "<video or audio>" --me "<name>"
notchscribe-engine "<folder recorded by the app>"      # it has meeting.json: it already knows the recorder
```

- Free and without network (the first run downloads about 500 MB of models). Less than a minute for an hour of call:
  run it in the foreground, waiting at most 10 minutes. It recognizes the language by itself.
- `--voices` uses the **voice library**: it names the voices the screen leaves anonymous and learns the ones with a
  sure name. Add it only if the user uses the library (`notchscribe-engine voices` shows some people) or asks for it:
  they are voiceprints, biometric data. For the app's folders the preset already decides.
- Other options: `--start`/`--stop` (a piece, `MM:SS`), `--speakers N` (exact number of voices), `--no-video`
  (audio only), `-o FOLDER`.
- A video `X.mov` makes the folder `X/` next to it: `transcript.md`, `engine.json` (raw data), `frames/`
  (screenshots when the screen changes). Then move the video into that folder, so they stay together.
- If `transcript.md` already exists the engine stops: ask the user before running it again with `--force`.

## 2. Read transcript.md

There is no automatic summary: summary, decisions and tasks are written by you, from the text. The transcripts are
written in English now; the ones written before are in Italian, with the same structure (both forms below).

- **Speakers** (`**Speakers (N):**`, before `**Hanno parlato (N):**`): reliable names. **Other names on screen**
  (`**Other names on screen**`, before `**Altri nomi a schermo**`): they may come from the chat list, they were not
  necessarily in the meeting.
- **Warnings** (`> ⚠️` at the top): read them all. Microphone muted on purpose: don't infer what was said there. A
  **"possible swap"** of names: tell the user and don't trust that name until it is cleared up.
- **Speaker Mapping** (`## Speaker Mapping`, table `| Voice | Name | How |`, before `| Voce | Nome | Come |`): for
  each voice the name and how it was found: marked on screen as "speaking" (Teams or Meet, N times out of M), the
  recorder, the only other person on screen, the recorder's microphone track (certain), recognised by voice
  (similarity 0.86), checked by hand. "Likely, to be checked" next to the recorder: the engine didn't know their voice
  from the microphone yet, check it from the content.
- **Voice 1, Voice 2…** (before `Voce 1, Voce 2…`; the line `> Unnamed voices:`, before `> Voci senza nome:`, typical
  of two-person calls): work out who is who from the content (who is called by name, who presents what, who the
  recorder is) and write in the note that you worked it out.
- **Microphone voices (M1, M2…)**, in the app's recordings: the recorder's microphone doesn't hold only them. An M
  voice without a name ("in the recorder's microphone but not the recorder") is not the recorder. In person it is
  someone in the room: work out who from the content and ask the user. In a call it is nearly always background noise
  or someone nearby (broken sentences, often in another language): ignore it and don't attribute its sentences to
  anyone.
- **Names cut** by the screen ("Elio R…"): complete them with the project's notes and the map.
- **Marked moments ⭐** (`## Marked moments ⭐`, before `## Momenti segnati ⭐`): the points the recorder wanted to
  fix, sometimes with a note of theirs.
- **Frames** (`## Frames`, before `## Frame`): each screenshot with its time and the biggest words (usually the
  slide's title).
- What was said is under `## Transcript` (before `## Trascrizione`).

**Correcting names** (only with the voice library in use and after the user's yes):
- wrong name: correct it in the paragraphs and in the row of the Speaker Mapping
  (`| M1 (1.4 min) | Elio Rossi | name given by hand |`), write "Mapping corrected by hand" at the top, then
  `notchscribe-engine voices --learn "<recording or folder>" --from "<folder>/transcript.md"`. The table says whether
  the voice was in the call (S…) or in the microphone (M…);
- a voice without a name whose owner is known: `notchscribe-engine voices --name "<folder>" --voice M1 --as "Elio Rossi"`;
- the user can do it alone in the app: `notchscribe://registrazione?cartella=<path>` (path URL-encoded, spaces =
  `%20`) shows "Who's this?" for each voice, `notchscribe://persone` all the unnamed voices grouped by similarity (on
  a Mac: `open "<link>"`);
- only who spoke at least a minute is learned. Who was heard only in calls is not recognised in person (at the
  microphone the voice is too different): they have to be named once from a recording with the microphone;
- other commands: `voices` (list), `voices --rename "Name" --to "Right name"`, `voices --forget "Name"`,
  `voices --collect "<recordings>"` (the unnamed voices of the old recordings).

## 3. Screenshots

Look at the candidates before choosing them (open the JPEG; the Frames section helps find them). Choose slides,
schemas, diagrams, tables and documents shown on screen; leave out lock screens, the call's grid, empty or repeated
frames. Copy them into `<notes>/<images>/<project>/` with a name that says what they are and doesn't repeat in the
notes (`2026-11-20 Project Alfa architecture.jpg`) and put them in the note with `![[<name>.jpg]]`, the name only, as
the app does (with `destination` `cartella`: `![…](<relative path>)`).

## 4. Where the note goes

- If the user points to a folder or a note to update, use that.
- Otherwise start from the **project map**, `00 - Projects and people map.md` in the notes folder (in the notes set
  up in Italian `00 - Mappa progetti e persone.md`): a `## <project>` section each, with the lines `- tag:`,
  `- people:`, `- keywords:`, `- Teams meetings:`, `- vault:` (its folders in the notes), `- code:` (in the Italian
  maps `etichetta`, `persone`, `parole`, `riunioni Teams`, `vault`, `codice`). The command
  `notchscribe-engine context --title "<meeting title>" --people "Elio Rossi, Giulia Bianchi"` tells the project and
  the latest related notes.
- In the project's folder, choose the subfolder already holding the material of the same kind (for example the calls
  with a person in "05 - Calls/Elio Rossi").
- **Projects split by sprint** ("NN - Sprint N…" folders): the note goes in the `Call` subfolder of the sprint running
  **on the day of the call**, that is the latest one that already existed that day. The day of the call is the
  `YYYY-MM-DD` at the start of the recording folder's name; the sprint's is the day its folder was created (on a Mac
  `stat -f %SB "<folder>"`). A call of 28 November written on 2 December still goes in the old sprint. If the right
  sprint has no `Call`, make it. `Documenti` is for the texts written by us, not for calls.
- Project not clear: the `notesWithoutProject` folder. **Never** in the `00_Transcriptions` folders.
- A project the map doesn't have, or new people: offer the user to update the map. New project folders only after
  their yes.
- File name: `YYYY-MM-DD - <short title>.md`, with the day of the call.

Before writing read the nearby notes of the same project (the latest calls; the notes with "Proposal",
"Architecture", "Onboarding" in the name; the folder's index if there is one): they help complete the names,
recognise the people and stay consistent with what is already written.

## 5. How the note is made

**Properties**: by hand write only `tags: [meeting, <topics>]` (plus `type` if needed). `date` with the time,
`minutes`, `project`, `client`, `participants`, `meeting` and `transcript` are written by `notchscribe-engine note`
(step 7), as for the notes saved by the app. Property names always in English (`date`, not `data`), whatever the
note's language; the notes written before have the Italian ones (`data`, `progetto`, `partecipanti`, `riunione`,
`trascrizione`, `nota`, `stato`), still read.

**Calls and meetings**, in this order (titles in the note's language, see the table above):
- `# <title>`, then **Participants**: who spoke and who was there without speaking, with their role if known;
- **Summary**;
- **Points of attention**, only if the recording's folder has `punti.md` or `punti-da-claude.md` (points the recorder
  wants for sure): each one developed with what the transcript says; if a point finds no match in the call, write it
  clearly instead of inventing;
- **Marked moments**, only if there are ⭐: for each one read a couple of minutes before and after, and write what was
  being said, why it matters (with the recorder's note, if any) and what follows from it;
- **Positions**: for each person with a role in the discussion, what they argued, proposed, objected or asked, and
  whether they changed their mind; a short sentence of the transcript in quotes when it conveys the idea. Where two
  people disagreed, explain both views;
- **Conclusions**: for each topic, decided, put off or left open, who agreed and who didn't, what happens now. Keep
  the decisions taken well apart from the ideas only floated;
- **Action items** (who does what, by when if said), **Key points**, **References** (step 7).

The length follows the call: a long meeting is not summed up in a page. Every topic discussed for more than a few
minutes has its own paragraph, with the reasoning and the concrete examples (numbers, documents, cases, dates).

**Other kinds**: technical proposal (Problem, Approach, Architecture, Sizing, Action items); onboarding or handover
(Key concepts, Tools, Useful links). Also in the note's language.

**Updating an existing note**: don't rewrite it. Make a new note with the version in the name ("Project Alfa
proposal v2.md"), with a section "Differences from the previous version" and the link to the original.

## 6. Tasks for the board

After the note offer the user the tasks taken in the meeting: who does what, project, due date if said. At most 12,
no vague ideas nor things already done during the call; titles in the note's language. Only after their yes, one per
task:

```bash
notchscribe-engine tasks --add "Send the cost estimate" --for "Elio Rossi" --project alfa \
    --due 2026-12-05 --status Waiting --note "<path of the note>"
```

`--for` and `--status Waiting` only for other people's tasks. The full rules (complete task, dates, tags) are in the
skill `tasks`. The action items stay in the note too.

## 7. References and transcript in the notes

At the bottom of the note, always (`## Riferimenti` in an Italian note):

```markdown
## References

- Transcript: `<recording folder>/transcript.md`
- Video: `<recording folder>/<video file>`
```

Then, with the note already saved in its place:
`notchscribe-engine note "<recording folder>" --note "<path of the note, inside the notes or full>"`

- It saves the transcript, without the technical parts, in
  `<project folder>/00_Transcriptions/<note name> (transcript).md` (`(trascrizione)` with the notes in Italian), adds
  `- Transcript: [[…]]` (`- Trascrizione: [[…]]`) at the top of the References and writes the call's properties. It
  works out the project from the note's folder with the map: that's why the note has to be written first, in its
  place.
- Date and time come from the folder's name (`YYYY-MM-DD HH-MM-SS`). With another name the command stops: add
  `--date YYYY-MM-DDTHH:MM`, the start time (in a downloaded Teams recording it is often in the file's name:
  `…-20260924_101412-…` means `2026-09-24T10:14`).
- `--no-properties` for a note that is not the call's one (for example the v2 of a proposal): the transcript goes in
  the notes all the same, the note gets only the link. `--vault FOLDER` for a notes folder other than the settings'
  one.
- It can be run again: a transcript already saved stays as it is. If the project map is missing the command stops:
  tell the user. The command follows `destination`: links `[[…]]` for Obsidian, relative links for a plain folder
  (and it also converts the `[[…]]` left in the note).

## Voices are biometric data

The voiceprints (`voci.json` and `voci-sconosciute.json`, in the app's support folder) must never be opened, copied,
put in a note or sent to an assistant. Only the names go in the notes.

## Known limits

- Call window minimized in the video: no names from the screen (the library recognises the voices already known).
- `.mkv` files give only the audio, without screenshots (macOS doesn't read them as video).
- Microphone and call on the same track (recordings made with other programs): the recorder's voice is separated by
  the model, so check the names more.
