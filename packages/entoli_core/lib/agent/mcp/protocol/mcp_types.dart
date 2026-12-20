/// What an MCP server describes and answers, read out of its JSON: the shapes
/// every protocol version means the same by. A field the server left out is
/// null rather than a guess.
library;

typedef Json = Map<String, Object?>;

/// [value] where it is a [T], else null.
T? jsonAs<T>(Object? value) => value is T ? value : null;

/// [value] where it is an object, else an empty one.
Json jsonObject(Object? value) =>
    value is Map ? value.cast<String, Object?>() : {};

List<Json> jsonObjects(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) item.cast<String, Object?>(),
];

/// Who the server says it is.
class McpServerInfo {
  const McpServerInfo({required this.name, this.title, this.version});

  McpServerInfo.fromJson(Json json)
    : name = jsonAs<String>(json["name"]) ?? "",
      title = jsonAs<String>(json["title"]),
      version = jsonAs<String>(json["version"]);

  final String name;
  final String? title;
  final String? version;
}

/// What a server offers, as its discovery says.
class McpCapabilities {
  const McpCapabilities({
    this.tools = false,
    this.prompts = false,
    this.resources = false,
    this.toolsChange = false,
    this.promptsChange = false,
    this.resourcesChange = false,
  });

  McpCapabilities.fromJson(Json json)
    : tools = json["tools"] is Map,
      prompts = json["prompts"] is Map,
      resources = json["resources"] is Map,
      toolsChange = jsonObject(json["tools"])["listChanged"] == true,
      promptsChange = jsonObject(json["prompts"])["listChanged"] == true,
      resourcesChange = jsonObject(json["resources"])["listChanged"] == true;

  final bool tools;
  final bool prompts;
  final bool resources;

  /// Whether the server says when each list changes, so a copy of it can
  /// be kept until then.
  final bool toolsChange;
  final bool promptsChange;
  final bool resourcesChange;

  bool get saysChanges => toolsChange || promptsChange || resourcesChange;
}

/// What the handshake found: the versions the server speaks, what it offers,
/// who it is and what it asks to be told about it.
class McpDiscovery {
  const McpDiscovery({
    required this.versions,
    required this.capabilities,
    this.server,
    this.instructions,
  });

  final List<String> versions;
  final McpCapabilities capabilities;
  final McpServerInfo? server;

  /// What the server asks a client to tell its model about it.
  final String? instructions;
}

/// What a tool's annotations claim. A server's word, never trusted: it
/// narrows what a read-only agent is offered and informs the classifier, and
/// decides nothing on its own.
class McpToolHints {
  const McpToolHints({
    this.readOnly = false,
    this.destructive = true,
    this.idempotent = false,
    this.openWorld = true,
  });

  McpToolHints.fromJson(Json json)
    : readOnly = json["readOnlyHint"] == true,
      destructive = json["destructiveHint"] != false,
      idempotent = json["idempotentHint"] == true,
      openWorld = json["openWorldHint"] != false;

  final bool readOnly;
  final bool destructive;
  final bool idempotent;
  final bool openWorld;

  Json toJson() => {
    "readOnlyHint": readOnly,
    "destructiveHint": destructive,
    "idempotentHint": idempotent,
    "openWorldHint": openWorld,
  };
}

/// A parameter a server asks to have mirrored into a header of its own
/// (`x-mcp-header`), read at [path] in a call's arguments.
class McpHeaderParam {
  const McpHeaderParam(this.path, this.header);

  final List<String> path;
  final String header;

  /// Its value in [arguments], or null where the call has none.
  Object? valueIn(Json arguments) {
    Object? at = arguments;
    for (final key in path) {
      if (at is! Map) return null;
      at = at[key];
    }
    return at;
  }
}

/// A tool definition the client must leave out, and why.
class McpInvalidTool implements Exception {
  const McpInvalidTool(this.name, this.reason);

  final String name;
  final String reason;

  @override
  String toString() => "MCP tool $name left out: $reason";
}

/// One tool a server offers.
class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.inputSchema,
    this.title,
    this.description,
    this.hints = const McpToolHints(),
    this.headerParams = const [],
  });

  /// The tool [json] defines, or [McpInvalidTool] where its `x-mcp-header`
  /// annotations break the transport's rules, which leave the tool out.
  factory McpToolInfo.fromJson(Json json) {
    final name = jsonAs<String>(json["name"]) ?? "";
    final schema = json["inputSchema"];
    if (name.isEmpty) throw McpInvalidTool(name, "it has no name");
    if (schema is! Map) throw McpInvalidTool(name, "it has no input schema");
    final input = schema.cast<String, Object?>();
    return McpToolInfo(
      name: name,
      title:
          jsonAs<String>(json["title"]) ??
          jsonAs<String>(jsonObject(json["annotations"])["title"]),
      description: jsonAs<String>(json["description"]),
      inputSchema: input,
      hints: McpToolHints.fromJson(jsonObject(json["annotations"])),
      headerParams: _headerParams(name, input),
    );
  }

  /// The parameters [schema] mirrors into headers. An annotation is allowed
  /// only on a primitive property reached from the root through `properties`
  /// alone, and its name must be a header token, unique ignoring case.
  static List<McpHeaderParam> _headerParams(String tool, Json schema) {
    final found = <McpHeaderParam>[];
    final seen = <String>{};
    void walk(Object? node, List<String>? path) {
      if (node is List) {
        for (final item in node) {
          walk(item, null);
        }
        return;
      }
      if (node is! Map) return;
      if (node.containsKey("x-mcp-header")) {
        final header = node["x-mcp-header"];
        if (path == null || path.isEmpty) {
          throw McpInvalidTool(tool, "x-mcp-header is not on a property");
        }
        if (header is! String || !_token.hasMatch(header)) {
          throw McpInvalidTool(tool, "x-mcp-header $header is not a header");
        }
        if (!const {"string", "integer", "boolean"}.contains(node["type"])) {
          throw McpInvalidTool(tool, "x-mcp-header $header is not a primitive");
        }
        if (!seen.add(header.toLowerCase())) {
          throw McpInvalidTool(tool, "x-mcp-header $header is named twice");
        }
        found.add(McpHeaderParam(path, header));
      }
      for (final MapEntry(:key, :value) in node.entries) {
        if (key == "properties" && value is Map && path != null) {
          for (final MapEntry(key: name, value: property) in value.entries) {
            walk(property, [...path, "$name"]);
          }
        } else {
          walk(value, null);
        }
      }
    }

    walk(schema, const []);
    return found;
  }

  static final _token = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

  final String name;
  final String? title;
  final String? description;
  final Json inputSchema;
  final McpToolHints hints;
  final List<McpHeaderParam> headerParams;

  String get shownName => title ?? name;
}

/// A block of what a tool, a prompt or a resource answers.
sealed class McpContent {
  const McpContent();

  /// The block from [json], or null for a kind this build does not know.
  static McpContent? fromJson(Json json) => switch (json["type"]) {
    "text" => McpText(jsonAs<String>(json["text"]) ?? ""),
    "image" => McpMedia.image(
      jsonAs<String>(json["data"]) ?? "",
      jsonAs<String>(json["mimeType"]) ?? "image/png",
    ),
    "audio" => McpMedia.audio(
      jsonAs<String>(json["data"]) ?? "",
      jsonAs<String>(json["mimeType"]) ?? "audio/wav",
    ),
    "resource_link" => McpResourceLink(McpResourceInfo.fromJson(json)),
    "resource" => McpEmbedded(
      McpResourceContents.fromJson(jsonObject(json["resource"])),
    ),
    _ => null,
  };

  /// How the model reads it, where it reads it as text.
  String get asText;
}

class McpText extends McpContent {
  const McpText(this.text);

  final String text;

  @override
  String get asText => text;
}

/// An image or a sound, base64.
class McpMedia extends McpContent {
  const McpMedia.image(this.data, this.mimeType) : image = true;
  const McpMedia.audio(this.data, this.mimeType) : image = false;

  final String data;
  final String mimeType;
  final bool image;

  @override
  String get asText => "[${image ? "image" : "audio"}: $mimeType]";
}

class McpResourceLink extends McpContent {
  const McpResourceLink(this.resource);

  final McpResourceInfo resource;

  @override
  String get asText => "[resource: ${resource.uri}]";
}

class McpEmbedded extends McpContent {
  const McpEmbedded(this.contents);

  final McpResourceContents contents;

  @override
  String get asText => contents.asText;
}

/// What `tools/call` answers.
class McpToolResult {
  const McpToolResult({
    required this.content,
    this.structured,
    this.isError = false,
  });

  McpToolResult.fromJson(Json json)
    : content = [
        for (final block in jsonObjects(json["content"]))
          ?McpContent.fromJson(block),
      ],
      structured = json["structuredContent"],
      isError = json["isError"] == true;

  final List<McpContent> content;
  final Object? structured;
  final bool isError;
}

class McpPromptArgument {
  const McpPromptArgument({
    required this.name,
    this.description,
    this.required = false,
  });

  McpPromptArgument.fromJson(Json json)
    : name = jsonAs<String>(json["name"]) ?? "",
      description = jsonAs<String>(json["description"]),
      required = json["required"] == true;

  final String name;
  final String? description;
  final bool required;
}

/// A prompt template a server offers the user.
class McpPromptInfo {
  const McpPromptInfo({
    required this.name,
    this.title,
    this.description,
    this.arguments = const [],
  });

  McpPromptInfo.fromJson(Json json)
    : name = jsonAs<String>(json["name"]) ?? "",
      title = jsonAs<String>(json["title"]),
      description = jsonAs<String>(json["description"]),
      arguments = [
        for (final argument in jsonObjects(json["arguments"]))
          McpPromptArgument.fromJson(argument),
      ];

  final String name;
  final String? title;
  final String? description;
  final List<McpPromptArgument> arguments;
}

class McpPromptMessage {
  const McpPromptMessage({required this.fromUser, required this.content});

  final bool fromUser;
  final McpContent content;
}

/// What `prompts/get` answers.
class McpPromptResult {
  const McpPromptResult({required this.messages, this.description});

  McpPromptResult.fromJson(Json json)
    : description = jsonAs<String>(json["description"]),
      messages = [
        for (final message in jsonObjects(json["messages"]))
          if (McpContent.fromJson(jsonObject(message["content"])) case final c?)
            McpPromptMessage(
              fromUser: message["role"] != "assistant",
              content: c,
            ),
      ];

  final String? description;
  final List<McpPromptMessage> messages;

  /// The messages as one text, each under who says it where they differ.
  String get asText {
    final speakers = {for (final m in messages) m.fromUser};
    return [
      for (final message in messages)
        speakers.length > 1
            ? "${message.fromUser ? "User" : "Assistant"}: "
                  "${message.content.asText}"
            : message.content.asText,
    ].join("\n\n");
  }
}

/// A resource a server lists, or one a result links to.
class McpResourceInfo {
  const McpResourceInfo({
    required this.uri,
    required this.name,
    this.title,
    this.description,
    this.mimeType,
    this.size,
  });

  McpResourceInfo.fromJson(Json json)
    : uri = jsonAs<String>(json["uri"]) ?? "",
      name = jsonAs<String>(json["name"]) ?? "",
      title = jsonAs<String>(json["title"]),
      description = jsonAs<String>(json["description"]),
      mimeType = jsonAs<String>(json["mimeType"]),
      size = jsonAs<int>(json["size"]);

  final String uri;
  final String name;
  final String? title;
  final String? description;
  final String? mimeType;
  final int? size;

  Json toJson() => {
    "uri": uri,
    "name": title ?? name,
    "description": ?description,
    "mimeType": ?mimeType,
    "size": ?size,
  };
}

/// A family of resources named by a URI template.
class McpResourceTemplate {
  const McpResourceTemplate({
    required this.uriTemplate,
    required this.name,
    this.title,
    this.description,
    this.mimeType,
  });

  McpResourceTemplate.fromJson(Json json)
    : uriTemplate = jsonAs<String>(json["uriTemplate"]) ?? "",
      name = jsonAs<String>(json["name"]) ?? "",
      title = jsonAs<String>(json["title"]),
      description = jsonAs<String>(json["description"]),
      mimeType = jsonAs<String>(json["mimeType"]);

  final String uriTemplate;
  final String name;
  final String? title;
  final String? description;
  final String? mimeType;

  Json toJson() => {
    "uriTemplate": uriTemplate,
    "name": title ?? name,
    "description": ?description,
    "mimeType": ?mimeType,
  };
}

/// What a resource holds: text, or bytes as base64.
sealed class McpResourceContents {
  const McpResourceContents(this.uri, this.mimeType);

  factory McpResourceContents.fromJson(Json json) {
    final uri = jsonAs<String>(json["uri"]) ?? "";
    final mimeType = jsonAs<String>(json["mimeType"]);
    return switch (json["text"]) {
      final String text => McpTextContents(uri, mimeType, text),
      _ => McpBlobContents(uri, mimeType, jsonAs<String>(json["blob"]) ?? ""),
    };
  }

  final String uri;
  final String? mimeType;

  String get asText;
}

class McpTextContents extends McpResourceContents {
  const McpTextContents(super.uri, super.mimeType, this.text);

  final String text;

  @override
  String get asText => text;
}

class McpBlobContents extends McpResourceContents {
  const McpBlobContents(super.uri, super.mimeType, this.blob);

  final String blob;

  @override
  String get asText =>
      "[${mimeType ?? "binary"} at $uri, ${blob.length * 3 ~/ 4} bytes]";
}

/// What reading a list's JSON needs: the items under [key], each read by
/// [read].
List<T> itemsOf<T>(Json result, String key, T Function(Json) read) => [
  for (final item in jsonObjects(result[key])) read(item),
];
