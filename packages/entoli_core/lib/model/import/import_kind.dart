/// One kind of thing an import brings over. A source imports each kind on its
/// own, so one that fails is named in the report and the rest still land.
enum ImportKind { chats, instructions, skills, agents, mcpServers }
