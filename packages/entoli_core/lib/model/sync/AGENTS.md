# Sync

See `../AGENTS.md` for the conversation log and the rest of the model notes.

## Merging two logs

`ChatMerge` (`model/sync/chat_merge.dart`) joins the log of a chat that went on
in two places, as records appended to the home device's. No deletion has to be
written down for it: a log is never rewritten, so a message it names and no
longer replays is one that device deleted. Two records exist for it.
`MessageRecord.follows` names a parent outright, the thread being read saying
nothing about where another device's message goes. `prune` forgets one message
and lifts what followed it, where `rewind` would take replies its device never
saw.
