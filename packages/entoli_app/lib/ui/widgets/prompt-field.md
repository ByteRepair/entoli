# The prompt field

See `AGENTS.md` for the section index.

`PromptField` is prose the model reads — a trigger's prompt, an agent's system
prompt, the profile's and a project's instructions — shown as markdown the way
the chat sets it, and a tap on it opens `PromptEditor`: the workspace
editor's file view (`TextFilePage`) over a `DraftDocument`, as an
`EditorKind.prompt`: set as a chat bubble sets prose, with no line numbers, and
with the preview, text size and wrapping a file has, its Save handing the text back
and leaving the back key asking first. It is one widget because the three
pages had grown three answers to one question — a field a few lines tall that
scrolled, for text that is written once, read many times, and often long.
`/skills` and `@agents` complete in it through `PromptCompletions`, the
editor's completion source over the composer's rules, where they mean
something (a prompt, which is dispatched through the library), and nothing
completes where they do not (instructions, where `@` pulls in a file). A
message edited in the chat opens the same editor as an
`EditorKind.message`.
