# A meeting in notchscribe

Imagine you missed the weekly sync for Project Alfa. Did the release slip? Who needs to follow up?
This walkthrough uses a fictional meeting and screenshots from the Mac app. You can follow the whole
example here without installing the app or using an assistant account.

For the interactive tour, [download notchscribe-demo.html](https://github.com/frabatx/notchscribe/releases/download/v1.1.0/notchscribe-demo.html)
and open it in a browser. If you already have the source ZIP, extract it and open `docs/demo.html`.

[During the call](#during-the-call) · [Transcript](#transcript) · [Draft](#draft) · [Tasks](#tasks) · [Try it in the app](#try-it-in-the-app)

## During the call

Sara has permission to record. She selects the Teams window, starts recording from the menu bar and
marks the moment when the team confirms Monday's date. The slide shows two release dates and one
open question.

<p align="center">
  <img src="readme/recording.gif" width="430" alt="The recording panel shows the Alfa release slide, captions and a marked moment">
</p>

[View the original sample slide](../resources/example/frames/frame_000240.jpg)

## Transcript

After the call, the Mac transcribes the audio. Marco needs a full week to test the ERP integration.
Giulia wants to ship the first version without waiting for it.

> **05:21 · Giulia Bianchi**<br>
> Agreed. So December 7 holds only if the credentials arrive by Wednesday. I'll ask the client for them today.

<p align="center">
  <img src="readme/transcript-dark.png" width="470" alt="Timestamped transcript with speakers Giulia, Marco and Sara">
</p>

## Draft

The assistant proposes a note. Here is an illustrative result you can check against the
[sample transcript](../resources/example/transcript.md). The app fills the name and date placeholders.

| Topic | What the team decided |
|---|---|
| November 30 | Ship the first version without the ERP integration. |
| December 7 | Keep the integration date only if test credentials arrive by Wednesday. |
| Reports | Compare a monthly PDF with a daily dashboard at Friday's demo. The format is still open. |

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="readme/draft-dark.png">
    <img src="readme/draft-light.png" width="470" alt="Review the suggested folder, text and action items before saving">
  </picture>
</p>

## Tasks

For a real meeting, Sara can keep the follow-ups she wants to track. She updates the plan, Giulia asks
for credentials and sends a summary, and Marco prepares the demo. Approved tasks appear on the board.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="readme/board-dark.png">
  <img src="readme/board-light.png" alt="Illustrative board showing multiple fictional projects grouped by task status">
</picture>

## Try it in the app

1. [Build the Mac app](guide.md#installation-step-by-step). Open the menu bar icon with a right-click
   and choose **Setup guide…**.
2. Select your assistant. Choose an empty Markdown folder in **Where notes go** to keep the example
   separate from your own notes.
3. Under **Try it**, choose **Prepare**. This sends a real request to your chosen assistant using a
   fictional transcript and slide. No call is recorded. Your account's usage limits or charges apply.
4. Open the draft. Check whether the November date, the December condition and the open question
   survived. The assistant's wording and output can vary.
5. Saving writes to the destination you selected. The trial skips the task board. Use **Remove the
   example** or **Finish** to move the sample and its saved files to the Trash. This does not undo
   a request already made to an assistant.

[README](../README.md) · [Data handling](../README.md#your-data) · [FAQ](faq.md)
