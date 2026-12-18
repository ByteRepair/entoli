import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:flutter_test/flutter_test.dart";

McpFormElicitation _form(
  Map<String, Object?> properties, {
  List<String> required = const [],
}) =>
    McpElicitation.fromJson({
          "message": "m",
          "requestedSchema": {
            "type": "object",
            "properties": properties,
            "required": required,
          },
        })
        as McpFormElicitation;

void main() {
  test(
    "each kind of field reads what was typed into the value the server wants",
    () {
      final fields = _form(
        {
          "name": {"type": "string", "minLength": 2},
          "age": {"type": "integer", "minimum": 0},
          "ok": {"type": "boolean"},
          "color": {
            "type": "string",
            "oneOf": [
              {"const": "r", "title": "Red"},
              {"const": "g", "title": "Green"},
            ],
          },
          "tags": {
            "type": "array",
            "items": {
              "enum": ["a", "b", "c"],
            },
          },
        },
        required: ["name"],
      ).fields;
      final [name, age, ok, color, tags] = fields;
      expect(name.required, isTrue);
      expect(name.read(" Ada "), "Ada");
      expect(age.read("41"), 41);
      expect(ok.read(McpBooleanField.yes), true);
      expect(color.choices.map((c) => c.title), ["Red", "Green"]);
      expect(color.read("Green"), "g");
      expect(tags.read("a, c"), ["a", "c"]);
    },
  );

  test("a typed answer outside the field's bounds is refused with why", () {
    final [name, age, email] = _form({
      "name": {"type": "string", "minLength": 2},
      "age": {"type": "integer", "maximum": 120},
      "email": {"type": "string", "format": "email"},
    }).fields;
    expect(() => name.read("A"), throwsA(isA<McpFieldError>()));
    expect(() => age.read("4.5"), throwsA(isA<McpFieldError>()));
    expect(() => age.read("200"), throwsA(isA<McpFieldError>()));
    expect(() => email.read("nobody"), throwsA(isA<McpFieldError>()));
  });

  test("a page to open is its own kind of request", () {
    final request = McpElicitation.fromJson({
      "mode": "url",
      "message": "Connect your account",
      "url": "https://example.com/connect?x=1",
    });
    expect(request, isA<McpUrlElicitation>());
    expect((request as McpUrlElicitation).url.host, "example.com");
  });

  test("an answer goes back in the shape the protocol names", () {
    expect(const McpAccepted({"a": 1}).toJson(), {
      "action": "accept",
      "content": {"a": 1},
    });
    expect(const McpDeclined().toJson(), {"action": "decline"});
    expect(const McpCancelled().toJson(), {"action": "cancel"});
  });
}
