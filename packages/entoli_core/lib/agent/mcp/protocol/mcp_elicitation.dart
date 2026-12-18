import "mcp_types.dart";

/// What a server asks the user in the middle of a call: a form to fill in,
/// or a page to open. Answered with an [McpElicitAnswer].
sealed class McpElicitation {
  const McpElicitation(this.message);

  /// The request in [json], or null for a mode this client does not take.
  static McpElicitation? fromJson(Json json) {
    final message = json["message"] is String ? json["message"] as String : "";
    return switch (json["mode"]) {
      "url" when json["url"] is String => McpUrlElicitation(
        message,
        Uri.parse(json["url"] as String),
      ),
      null || "form" => McpFormElicitation(
        message,
        McpFormField.allIn(
          json["requestedSchema"] is Map
              ? (json["requestedSchema"] as Map).cast<String, Object?>()
              : const {},
        ),
      ),
      _ => null,
    };
  }

  /// What the server says it wants, its own words.
  final String message;
}

class McpFormElicitation extends McpElicitation {
  const McpFormElicitation(super.message, this.fields);

  final List<McpFormField> fields;
}

/// A page the user is asked to open, which neither the app nor the model
/// reads: the user signs in or pays there, out of everyone's sight.
class McpUrlElicitation extends McpElicitation {
  const McpUrlElicitation(super.message, this.url);

  final Uri url;
}

/// How the user answered: what they filled in, a refusal, or nothing.
sealed class McpElicitAnswer {
  const McpElicitAnswer();

  Json toJson();
}

class McpAccepted extends McpElicitAnswer {
  const McpAccepted([this.content]);

  /// The form's values by field, or null for an opened page.
  final Json? content;

  @override
  Json toJson() => {"action": "accept", "content": ?content};
}

class McpDeclined extends McpElicitAnswer {
  const McpDeclined();

  @override
  Json toJson() => {"action": "decline"};
}

class McpCancelled extends McpElicitAnswer {
  const McpCancelled();

  @override
  Json toJson() => {"action": "cancel"};
}

/// A typed answer that does not fit its field, worded for the user.
class McpFieldError implements Exception {
  const McpFieldError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One field of a form a server asks for, which reads what the user typed or
/// picked into the value the server's schema wants.
sealed class McpFormField {
  const McpFormField({
    required this.key,
    required this.required,
    this.title,
    this.description,
  });

  /// The fields of [schema], in its order; one of a kind this build does
  /// not know is left out.
  static List<McpFormField> allIn(Json schema) {
    final required = {
      if (schema["required"] case final List names)
        for (final name in names) "$name",
    };
    final properties = schema["properties"];
    if (properties is! Map) return const [];
    return [
      for (final MapEntry(:key, :value) in properties.entries)
        if (value is Map)
          ?_field(
            "$key",
            value.cast<String, Object?>(),
            required.contains(key),
          ),
    ];
  }

  static McpFormField? _field(String key, Json json, bool required) {
    final title = json["title"] is String ? json["title"] as String : null;
    final description = json["description"] is String
        ? json["description"] as String
        : null;
    final choices = McpChoiceField.choicesIn(json);
    if (choices != null) {
      return McpChoiceField(
        key: key,
        required: required,
        title: title,
        description: description,
        choices: choices,
        multiple: json["type"] == "array",
        initial: json["default"],
      );
    }
    return switch (json["type"]) {
      "string" => McpTextField(
        key: key,
        required: required,
        title: title,
        description: description,
        initial: json["default"] is String ? json["default"] as String : null,
        minLength: json["minLength"] is int ? json["minLength"] as int : null,
        maxLength: json["maxLength"] is int ? json["maxLength"] as int : null,
        format: json["format"] is String ? json["format"] as String : null,
      ),
      "number" || "integer" => McpNumberField(
        key: key,
        required: required,
        title: title,
        description: description,
        whole: json["type"] == "integer",
        initial: json["default"] is num ? json["default"] as num : null,
        minimum: json["minimum"] is num ? json["minimum"] as num : null,
        maximum: json["maximum"] is num ? json["maximum"] as num : null,
      ),
      "boolean" => McpBooleanField(
        key: key,
        required: required,
        title: title,
        description: description,
        initial: json["default"] is bool ? json["default"] as bool : null,
      ),
      _ => null,
    };
  }

  final String key;
  final bool required;
  final String? title;
  final String? description;

  String get label => title ?? key;

  /// The choices the user picks from; empty for a field typed into.
  List<McpChoice> get choices => const [];

  /// What the field starts with, as the user sees it.
  String? get shownDefault;

  /// What [typed] is as this field's value, or an [McpFieldError].
  Object read(String typed);
}

/// One answer of a choice field: what the server is sent, and what the user
/// reads.
class McpChoice {
  const McpChoice(this.value, [String? title]) : title = title ?? value;

  final String value;
  final String title;
}

class McpTextField extends McpFormField {
  const McpTextField({
    required super.key,
    required super.required,
    super.title,
    super.description,
    this.initial,
    this.minLength,
    this.maxLength,
    this.format,
  });

  final String? initial;
  final int? minLength;
  final int? maxLength;

  /// `email`, `uri`, `date` or `date-time`.
  final String? format;

  @override
  String? get shownDefault => initial;

  @override
  Object read(String typed) {
    final text = typed.trim();
    if (minLength case final min? when text.length < min) {
      throw McpFieldError("$label needs at least $min characters.");
    }
    if (maxLength case final max? when text.length > max) {
      throw McpFieldError("$label takes at most $max characters.");
    }
    final fits = switch (format) {
      "email" => RegExp(r"^[^@\s]+@[^@\s]+$").hasMatch(text),
      "uri" => Uri.tryParse(text)?.hasScheme ?? false,
      "date" =>
        RegExp(r"^\d{4}-\d{2}-\d{2}$").hasMatch(text) &&
            DateTime.tryParse(text) != null,
      "date-time" => DateTime.tryParse(text) != null,
      _ => true,
    };
    if (!fits) throw McpFieldError("$label is not a valid $format.");
    return text;
  }
}

class McpNumberField extends McpFormField {
  const McpNumberField({
    required super.key,
    required super.required,
    required this.whole,
    super.title,
    super.description,
    this.initial,
    this.minimum,
    this.maximum,
  });

  final bool whole;
  final num? initial;
  final num? minimum;
  final num? maximum;

  @override
  String? get shownDefault => initial?.toString();

  @override
  Object read(String typed) {
    final number = whole
        ? int.tryParse(typed.trim())
        : num.tryParse(typed.trim());
    if (number == null) {
      throw McpFieldError("$label is a ${whole ? "whole " : ""}number.");
    }
    if ((minimum != null && number < minimum!) ||
        (maximum != null && number > maximum!)) {
      throw McpFieldError(
        "$label is from ${minimum ?? "any"} to ${maximum ?? "any"}.",
      );
    }
    return number;
  }
}

class McpBooleanField extends McpFormField {
  const McpBooleanField({
    required super.key,
    required super.required,
    super.title,
    super.description,
    this.initial,
  });

  final bool? initial;

  static const yes = "Yes";
  static const no = "No";

  @override
  List<McpChoice> get choices => const [McpChoice(yes), McpChoice(no)];

  @override
  String? get shownDefault => initial == null ? null : (initial! ? yes : no);

  @override
  Object read(String typed) => switch (typed) {
    yes => true,
    no => false,
    _ => throw McpFieldError("$label is yes or no."),
  };
}

/// A field picked from a list: one answer, or several where [multiple],
/// sent as their values.
class McpChoiceField extends McpFormField {
  const McpChoiceField({
    required super.key,
    required super.required,
    required this.choices,
    required this.multiple,
    super.title,
    super.description,
    this.initial,
  });

  /// The choices of a string or array schema, by any of the forms the
  /// schema allows, or null where it has none.
  static List<McpChoice>? choicesIn(Json json) {
    final items = json["items"] is Map
        ? (json["items"] as Map).cast<String, Object?>()
        : null;
    final from = items ?? json;
    final titled = from["oneOf"] ?? from["anyOf"];
    if (titled is List) {
      return [
        for (final option in titled)
          if (option is Map && option["const"] is String)
            McpChoice(
              option["const"] as String,
              option["title"] is String ? option["title"] as String : null,
            ),
      ];
    }
    final values = from["enum"];
    if (values is! List) return null;
    final names = json["enumNames"] is List ? json["enumNames"] as List : null;
    return [
      for (final (i, value) in values.indexed)
        McpChoice(
          "$value",
          names != null && i < names.length ? "${names[i]}" : null,
        ),
    ];
  }

  @override
  final List<McpChoice> choices;
  final bool multiple;
  final Object? initial;

  @override
  String? get shownDefault => switch (initial) {
    final String value => _titleOf(value),
    final List values => values.map((v) => _titleOf("$v")).join(", "),
    _ => null,
  };

  String _titleOf(String value) =>
      choices.where((c) => c.value == value).firstOrNull?.title ?? value;

  /// Several picks arrive joined by commas, as the question panel sends them.
  @override
  Object read(String typed) {
    McpChoice pick(String title) => choices.firstWhere(
      (c) => c.title == title.trim() || c.value == title.trim(),
      orElse: () => throw McpFieldError("$title is not one of $label's."),
    );
    if (!multiple) return pick(typed).value;
    return [
      for (final part in typed.split(","))
        if (part.trim().isNotEmpty) pick(part).value,
    ];
  }
}
