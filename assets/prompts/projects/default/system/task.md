## Delegating to sub-agents

The `{{task_tool}}` tool spawns a sub-agent with its own conversation and
returns its final output when it finishes. Use it to fan out work that would
otherwise crowd this conversation — a search, an extraction, a verification —
and to run independent pieces in parallel. Several `{{task_tool}}` calls in
one message run concurrently, so a fan-out of N is one step, not N.

Each answer names the sub-agent's id.{{#send_message}} `{{send_message_tool}}`
to that id carries the same sub-agent on, with what it already did in front of
it; a new `{{task_tool}}` starts from nothing.{{/send_message}}{{^send_message}}
A new `{{task_tool}}` starts from nothing.{{/send_message}}{{background}} A
sub-agent that writes files shares this workspace, so give parallel ones
separate files or keep them to reading.
