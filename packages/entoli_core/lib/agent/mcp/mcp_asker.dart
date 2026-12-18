import "../../model/agent_backend.dart" show AgentEvent, QuestionRequestEvent;
import "../../model/ask.dart";
import "../../model/l10n/translation.dart";
import "../../model/link_launcher.dart";
import "../tools/turn.dart";
import "protocol/mcp_session.dart";

/// What a server asks for in the middle of a call, put to the user in the
/// chat as the agent's own questions are: a form as one question a field, a
/// page as a question whether to open it. The server's words are shown as
/// they are, under its name; nothing of them reaches the model.
class TurnMcpAsker implements McpAsker {
  TurnMcpAsker({
    required this.server,
    required this.turn,
    required this.show,
    required this.launcher,
    required this.callId,
  });

  final String server;
  final Turn turn;
  final void Function(AgentEvent event) show;
  final LinkLauncher launcher;

  /// The call the questions belong to; each round gets an id of its own.
  final String callId;
  var _round = 0;

  /// How many times a form is put again after an answer that does not fit.
  static const _tries = 3;

  @override
  Future<McpElicitAnswer> elicit(McpElicitation request) => switch (request) {
    McpFormElicitation() => _fill(request),
    McpUrlElicitation() => _open(request),
  };

  Future<McpElicitAnswer> _fill(McpFormElicitation form) async {
    if (form.fields.isEmpty) return _confirm(form);
    String? problem;
    for (var i = 0; i < _tries; i++) {
      final questions = [
        for (final (at, field) in form.fields.indexed)
          _FieldQuestion(
            server,
            field,
            form.message,
            problem: at == 0 ? problem : null,
          ),
      ];
      final answers = await _ask(questions);
      if (answers == null) return const McpCancelled();
      if (answers.contains(_FieldQuestion.decline)) return const McpDeclined();
      try {
        return McpAccepted({
          for (final (at, field) in form.fields.indexed)
            if (answers[at] case final String typed
                when typed.trim().isNotEmpty)
              field.key: field.read(typed)
            else if (field.required)
              field.key: throw McpFieldError("${field.label} is required."),
        });
      } on McpFieldError catch (e) {
        problem = e.message;
      }
    }
    return const McpCancelled();
  }

  /// A form with nothing to fill in, which asks only for a yes.
  Future<McpElicitAnswer> _confirm(McpFormElicitation form) async {
    final answers = await _ask([_ConfirmQuestion(server, form.message)]);
    return switch (answers?.firstOrNull) {
      null => const McpCancelled(),
      _ConfirmQuestion.accept => const McpAccepted({}),
      _ => const McpDeclined(),
    };
  }

  /// The page opens only where the user says so, and in their browser,
  /// where what they do is theirs alone.
  Future<McpElicitAnswer> _open(McpUrlElicitation page) async {
    final answers = await _ask([_PageQuestion(server, page)]);
    final answer = answers?.firstOrNull;
    if (answer == null) return const McpCancelled();
    if (answer != _PageQuestion.open) return const McpDeclined();
    return await launcher.openExternal(page.url)
        ? const McpAccepted()
        : const McpCancelled();
  }

  /// The answers, or null where the user answered none of them.
  Future<List<String?>?> _ask(List<AskQuestion> questions) async {
    final request = AskRequest(
      id: "$callId.mcp${_round++}",
      questions: questions,
      argumentsJson: askQuestionsJson(questions),
    );
    show(QuestionRequestEvent(request));
    final answers = await turn.answer(request);
    return answers.every((answer) => answer == null) ? null : answers;
  }
}

/// One field of a server's form: its choices to pick, or a value to type,
/// and always a way to refuse the whole form.
class _FieldQuestion extends AskQuestion {
  _FieldQuestion(
    this.server,
    this.field,
    this.message, {
    this.problem,
    Translations? tr,
  }) : super(
         question: field.label,
         summary: [
           (tr ?? englishWords).transcript.mcpAsks(server: server),
           message,
           ?field.description,
           ?problem,
         ].join("\n\n"),
         options: [
           for (final choice in field.choices)
             AskOption(label: choice.title, value: choice.title),
           if (field.choices.isEmpty && field.shownDefault != null)
             AskOption(label: field.shownDefault!),
           AskOption(
             label: (tr ?? englishWords).transcript.mcpDecline,
             value: decline,
           ),
         ],
       );

  /// The answer that refuses the form, which no typed answer can be.
  static const decline = "\u0000decline";

  final String server;
  final McpFormField field;
  final String message;
  final String? problem;

  @override
  _FieldQuestion shown(Translations tr) =>
      _FieldQuestion(server, field, message, problem: problem, tr: tr);
}

/// Whether to open a page a server asks the user to visit, its address in
/// full so they can see where it goes.
class _PageQuestion extends AskQuestion {
  _PageQuestion(this.server, this.page, [Translations? tr])
    : super(
        question: (tr ?? englishWords).transcript.mcpOpenPageQuestion(
          server: server,
          url: "${page.url}",
        ),
        summary: [
          page.message,
          (tr ?? englishWords).transcript.mcpOnlyInBrowser,
        ].join("\n\n"),
        options: [
          AskOption(
            label: (tr ?? englishWords).transcript.mcpOpenPage,
            value: open,
          ),
          AskOption(
            label: (tr ?? englishWords).transcript.mcpDecline,
            value: _FieldQuestion.decline,
          ),
        ],
      );

  static const open = "\u0000open";

  final String server;
  final McpUrlElicitation page;

  @override
  _PageQuestion shown(Translations tr) => _PageQuestion(server, page, tr);
}

/// A server's question with nothing to fill in: yes, or no.
class _ConfirmQuestion extends AskQuestion {
  _ConfirmQuestion(this.server, this.message, [Translations? tr])
    : super(
        question: message,
        summary: (tr ?? englishWords).transcript.mcpAsks(server: server),
        options: [
          AskOption(
            label: (tr ?? englishWords).transcript.mcpAccept,
            value: accept,
          ),
          AskOption(
            label: (tr ?? englishWords).transcript.mcpDecline,
            value: _FieldQuestion.decline,
          ),
        ],
      );

  static const accept = "\u0000accept";

  final String server;
  final String message;

  @override
  _ConfirmQuestion shown(Translations tr) =>
      _ConfirmQuestion(server, message, tr);
}
