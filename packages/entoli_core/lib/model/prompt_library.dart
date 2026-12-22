import "cards/skill_card.dart";
import "frontmatter.dart";
import "models.dart";
import "skill_listing.dart";

/// One skill or agent: YAML frontmatter, then a skill's template or an agent's
/// system prompt.
class PromptDocument {
  const PromptDocument({
    required this.kind,
    required this.name,
    required this.frontmatter,
    required this.body,
    this.metadata = const {},
    this.cards = const {},
    this.listing = SkillListing.installed,
  });

  final CompletionKind kind;
  final String name;
  final Map<String, String> frontmatter;
  final String body;

  /// The spec's `metadata:` extension point, where Entoli's per-client keys
  /// (`argument-hint`, `user-invocable`, `disable-model-invocation`) live.
  final Map<String, String> metadata;

  /// A skill's cards by name. See `docs/cards/`.
  final Map<String, SkillCard> cards;

  /// How much of a skill the system prompt carries.
  final SkillListing listing;

  String? get description => frontmatter["description"];

  /// What the marketplace files a skill under, comma-joined.
  String? get tags => metadata["tags"];

  String? get argumentHint => metadata["argument-hint"];

  /// Whether the `/` menu offers it; false leaves the skill reachable only by
  /// the model.
  bool get userInvocable =>
      metadata["user-invocable"]?.toLowerCase() != "false";

  /// Whether the model may load it through the `skill` tool; false reserves it
  /// for `/name`.
  bool get modelInvocable =>
      metadata["disable-model-invocation"]?.toLowerCase() != "true";

  /// Whether `/name` runs code (the closed set in `wired_skill.dart`) rather
  /// than expanding the body as a prompt template.
  bool get isCallback => metadata["invocation"] == "callback";

  bool get modelLoadable => modelInvocable && !isCallback;

  CompletionOption get option => CompletionOption(
    name: name,
    description: description,
    argumentHint: argumentHint,
  );

  PromptDocument copyWith({
    CompletionKind? kind,
    String? name,
    Map<String, String>? frontmatter,
    String? body,
    Map<String, String>? metadata,
    Map<String, SkillCard>? cards,
    SkillListing? listing,
  }) => PromptDocument(
    kind: kind ?? this.kind,
    name: name ?? this.name,
    frontmatter: frontmatter ?? this.frontmatter,
    body: body ?? this.body,
    metadata: metadata ?? this.metadata,
    cards: cards ?? this.cards,
    listing: listing ?? this.listing,
  );

  /// Reads only the top-level scalars and one nested `metadata:` map; parsing
  /// lives in [Frontmatter] so the build-time generators can share it.
  factory PromptDocument.parse(
    CompletionKind kind,
    String name,
    String source,
  ) {
    final parsed = Frontmatter.parse(source);
    return PromptDocument(
      kind: kind,
      name: name,
      frontmatter: parsed.scalars,
      metadata: parsed.metadata,
      body: parsed.body,
    );
  }

  /// The wire's shape, for a paired device's library.
  Map<String, dynamic> toJson() => {
    "kind": kind.name,
    "name": name,
    "frontmatter": frontmatter,
    "metadata": metadata,
    "body": body,
    "cards": {
      for (final MapEntry(:key, :value) in cards.entries) key: value.toJson(),
    },
  };

  factory PromptDocument.fromJson(Map<String, dynamic> json) => PromptDocument(
    kind: CompletionKind.values.byName(json["kind"] as String),
    name: json["name"] as String,
    frontmatter: (json["frontmatter"] as Map).cast<String, String>(),
    metadata: (json["metadata"] as Map).cast<String, String>(),
    body: json["body"] as String,
    cards: {
      for (final MapEntry(:key, :value)
          in ((json["cards"] as Map?) ?? const {}).entries)
        key as String: SkillCard.fromJson((value as Map).cast()),
    },
  );
}

/// Somewhere prompt files come from: the app's assets or a user directory.
abstract class PromptSource {
  Future<List<PromptDocument>> load(CompletionKind kind);
}

/// Every skill and agent the app offers: the whole of what the composer's `/`
/// and `@` menus show, owned by Entoli rather than a backend.
class PromptLibrary {
  /// [documents] are in precedence order, lowest first, so a `$ENTOLI_CONFIG`
  /// file overrides the preset of the same name.
  PromptLibrary(Iterable<PromptDocument> documents) {
    for (final document in documents) {
      _byKind.putIfAbsent(document.kind, () => {})[document.name] = document;
    }
  }

  static final empty = PromptLibrary(const []);

  final Map<CompletionKind, Map<String, PromptDocument>> _byKind = {};

  static Future<PromptLibrary> from(List<PromptSource> sources) async {
    final documents = <PromptDocument>[];
    for (final source in sources) {
      for (final kind in CompletionKind.values) {
        documents.addAll(await source.load(kind));
      }
    }
    return PromptLibrary(documents);
  }

  List<PromptDocument> entries(CompletionKind kind) {
    final byName = _byKind[kind];
    if (byName == null) return const [];
    return (byName.keys.toList()..sort()).map((name) => byName[name]!).toList();
  }

  /// What the composer's menus offer; `user-invocable: false` leaves a document
  /// out, agents included.
  List<CompletionOption> options(CompletionKind kind) => [
    for (final document in entries(kind))
      if (document.userInvocable) document.option,
  ];

  PromptDocument? find(CompletionKind kind, String name) =>
      _byKind[kind]?[name];

  /// Every entry, each kind in turn.
  List<PromptDocument> get all => [
    for (final kind in CompletionKind.values) ...entries(kind),
  ];

  /// The block marking what only a turn that credits Entoli reads:
  /// `{{#signed}}…{{/signed}}`, or the `{{^signed}}` inverse.
  static const _attributionBlock = "signed";

  /// This library as a turn reads skill bodies: attribution blocks kept where
  /// [credit] and dropped where not; agents are untouched.
  PromptLibrary withAttribution({required bool credit}) {
    final kept = {if (credit) _attributionBlock};
    var changed = false;
    final documents = <PromptDocument>[];
    for (final document in all) {
      final body = document.kind == CompletionKind.skill
          ? resolveBlocks(
              document.body,
              known: const {_attributionBlock},
              kept: kept,
            )
          : document.body;
      if (body == document.body) {
        documents.add(document);
      } else {
        changed = true;
        documents.add(document.copyWith(body: body));
      }
    }
    return changed ? PromptLibrary(documents) : this;
  }
}

/// A message that is nothing but `/name` plus arguments; the name may not hold
/// a slash, and this matches what `activeCompletionToken` offers.
final RegExp skillReference = RegExp(r"^/([^\s/]+)(?:\s+([\s\S]*))?$");

/// `@name` addresses an agent only where the handle starts, so `me@general` and
/// `a@b.c` are not mentions; markdown around a handle still is.
final _mention = RegExp(r"(?<![\w.-])@([\w.-]+)");

/// The skill and agent names [text] mentions that the library knows, sigils on,
/// for [Message.references]. See "Skills and agents" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
List<String> promptReferences(String text, PromptLibrary? library) => {
  // A callback's body is the user's note, not a prompt for the model.
  if (skillReference.firstMatch(text.trim())?.group(1) case final name?)
    if (library?.find(CompletionKind.skill, name) case final document?
        when !document.isCallback)
      "${CompletionKind.skill.trigger}$name",
  if (library != null)
    for (final name in mentionsIn(text, library))
      "${CompletionKind.agent.trigger}$name",
}.toList();

/// The task the model is given: the recorded skill's body with its arguments, or
/// [text] unchanged.
String expandedPrompt(
  String text,
  List<String> references,
  PromptLibrary? library,
) {
  final sent = sentSkill(text, references, library);
  return sent == null
      ? text
      : withArguments(sent.document.body, sent.arguments);
}

/// The skill [text] sends as `/name` and what it was given, where
/// [references] recorded it and [library] still holds it.
({PromptDocument document, String arguments})? sentSkill(
  String text,
  List<String> references,
  PromptLibrary? library,
) {
  final match = skillReference.firstMatch(text.trim());
  if (match == null) return null;
  final name = match.group(1)!;
  if (!references.contains("${CompletionKind.skill.trigger}$name")) return null;
  final document = library?.find(CompletionKind.skill, name);
  if (document == null || document.isCallback) return null;
  return (document: document, arguments: match.group(2) ?? "");
}

/// A template with the user's arguments in it: `$ARGUMENTS` substituted where
/// present, appended otherwise; the one rule for both the `/name` expansion and
/// the `skill` tool.
String withArguments(String body, String arguments) {
  if (body.contains(r"$ARGUMENTS")) {
    return body.replaceAll(r"$ARGUMENTS", arguments);
  }
  return arguments.isEmpty ? body : "$body\n\n$arguments";
}

final _blockTag = RegExp(r"\{\{([#^/])(\w+)\}\}");

/// [content] with `{{#name}}…{{/name}}` kept where [name] is in [kept] and
/// `{{^name}}…{{/name}}` where it is not; only [known] names are blocks, blocks
/// nest, and an unclosed tag is text.
String resolveBlocks(
  String content, {
  required Set<String> known,
  required Set<String> kept,
}) {
  // A lone closing tag or a slot is left as it is.
  if (!content.contains("{{#") && !content.contains("{{^")) return content;
  // The root is the block nothing closes; the rest are the blocks still open.
  final blocks = <_Block>[_Block.root()];
  var at = 0;
  for (final tag in _blockTag.allMatches(content)) {
    final name = tag[2]!;
    final sigil = tag[1]!;
    final top = blocks.last;
    top.text.write(content.substring(at, tag.start));
    if (!top.block) {
      // Inside a name that is not a block, text stays as it was written.
      if (sigil == "/" && name == top.name) {
        blocks.removeLast();
        blocks.last.text.write("${top.tag}${top.text}${tag[0]}");
      } else if (sigil != "/" && name == top.name) {
        blocks.add(_Block(name, tag[0]!, block: false));
      } else {
        top.text.write(tag[0]!);
      }
    } else if (sigil == "/") {
      if (top.name == name) {
        blocks.removeLast();
        if (top.keep) blocks.last.text.write(top.text);
      } else {
        top.text.write(tag[0]!);
      }
    } else {
      final block = known.contains(name);
      blocks.add(
        _Block(
          name,
          tag[0]!,
          block: block,
          keep:
              block &&
              (sigil == "#" ? kept.contains(name) : !kept.contains(name)),
        ),
      );
    }
    at = tag.end;
  }
  // Whatever is still open never closed: its tags were only ever text.
  final out = blocks.first.text;
  for (final block in blocks.skip(1)) {
    out
      ..write(block.tag)
      ..write(block.text);
  }
  out.write(content.substring(at));
  return out.toString();
}

/// One open block: the tag it opened with and what it holds so far.
class _Block {
  _Block(this.name, this.tag, {required this.block, this.keep = false});

  /// The root every write starts from; its empty name matches no tag.
  _Block.root() : this("", "", block: true);

  final String name;
  final String tag;
  final bool block;
  final bool keep;
  final StringBuffer text = StringBuffer();
}

/// The agents the message asked to hand work to, sigils off, in order; off the
/// record, since mentions were resolved when the message was composed.
List<String> mentionedAgents(List<String> references) =>
    references.map(nameOf).nonNulls.toList();

/// The member name an author stamp carries, sigil off; a stamp that is not an
/// agent names nothing.
String? nameOf(String? author) => author == null
    ? null
    : author.startsWith(CompletionKind.agent.trigger)
    ? author.substring(CompletionKind.agent.trigger.length)
    : null;

/// Whether the room sent [message] to [viewer] (a bare name), or for null
/// whether it is a sub-agent's unrouted task; only a user message is mail.
bool addressedTo(Message message, String? viewer) {
  if (message.role != MessageRole.user) return false;
  final to = message.addressees;
  if (viewer == null) return to.isEmpty;
  return to.map(nameOf).contains(viewer);
}

/// The members [text] addresses, in order; a name the library does not know is
/// prose, not an address.
List<String> mentionsIn(String text, PromptLibrary library) => _mention
    .allMatches(text)
    .map((m) => m.group(1)!)
    .where((name) => library.find(CompletionKind.agent, name) != null)
    .toSet()
    .toList();
