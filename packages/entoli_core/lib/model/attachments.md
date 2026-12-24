# Attachments

See `AGENTS.md` for the section index.

## Attachments

The `+` button offers Image and File, and Camera where the port's
`canTakePhoto` says there is one (the phones; see "The camera" in
`packages/entoli_files/lib/AGENTS.md`). Image and File open the same chooser
and differ only in its filter, and all three share one path: `pickAttachments`
asks the `FilePicker` port (`entoli_files` behind it, faked in tests) and
hands back `Attachment`s of filename, mime type and bytes.

A paste is the other way in. `ClipboardFiles` answers what the clipboard holds
that is not text, and the composer's Ctrl/Cmd+V and its menu's Paste ask it
before the field's own paste, which runs only when it found nothing. The answer
is the runner's (`readFiles` on the `agent_chat/clipboard` channel, beside the
rich copy), since Flutter's clipboard reads text alone, and each runner ranks
the same way: a file list over text, because a file manager's copy carries the
names as text too; text over an image, because a spreadsheet's cells carry a
picture of themselves. A file comes back as a path the Dart side reads, or as
bytes with a name and type where the runner has them. Android's keyboards
hand an image over as inserted content rather than a clip, which the field's
`contentInsertionConfiguration` takes.

The menu is `ComposerMenu`, since the field's offers Paste for text alone. It
asks `hasFiles` first, which the phones answer from the clipboard's types:
reading it is what shows Android's toast and iOS's Allow Paste prompt. With no
files the menu is the field's own, whose Paste on iOS never prompts.
`PasteboardFiles` reads `UIPasteboard` itself, an item provider's load being
refused where the pasteboard's asks, and makes a HEIC photo a JPEG.

Bytes are saved under the chat's `resources/` and the message keeps a `FilePart`
naming the resource. That is what makes an edit or a regenerate work: the parts
are in `conv.jsonl`, so a resend passes the parts along and never touches the
bytes — `saveAttachments` is the composer's alone, and an `Attachment` is only
ever a file on its way to disk.

It used to be both. A resend read every attachment back into `Attachment`s so
the turn could be sent with them, and `saveAttachments` then had to notice they
were already saved and not save them twice. Once the projection read the bytes
itself, that whole round trip was reading a file to hand it back to the code
that had just written it — so the load went, and `Attachment.resource`, which
existed for no other reason, went with it.

It is also what the model sees. `projectionOf` reads each resource back through
the loader the backend hands it, so an image is an image on every reading of the
conversation and not only on the turn that arrived with it; see "The projection"
in `projection.md` for the reader, the reason it is asynchronous, and what a
resource that has gone leaves behind.

The store's resource I/O is async where the rest of it is sync: a JSON file is
small enough to write on the UI thread, an attachment is not.
