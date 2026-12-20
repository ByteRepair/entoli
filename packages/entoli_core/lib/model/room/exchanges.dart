import "../models.dart";
import "floor.dart";
import "loading.dart";
import "room_host.dart";
import "room_view.dart";

/// What the user and an assistant said to each other outside a turn, kept as
/// messages of the chat once they part no reply from its turn, and taking no
/// place from one Continue could carry on: that is offered only on the chat's
/// last message. Held until then.
///
/// A voice exchange is spoken and carries what was said to the voice; a
/// desktop-control exchange is an ordinary exchange in the chat.
final class Exchanges {
  Exchanges(
    this._view,
    this._floor,
    this._loading, {
    required this._compose,
    required this._newId,
    required this._firstSaid,
  });

  final RoomView _view;
  final Floor _floor;
  final Loading _loading;
  final Message Function(String heard, {required bool spoken}) _compose;
  final String Function() _newId;

  /// See [RoomHost.firstSaid]: a chat can open on an exchange.
  final void Function(String text) _firstSaid;

  final _held = <({ChatExchange exchange, bool spoken})>[];

  /// Something is held, which goes with the room.
  bool get isHolding => _held.isNotEmpty;

  Future<void> add(ChatExchange exchange, {bool spoken = false}) async {
    _held.add((exchange: exchange, spoken: spoken));
    await _loading.done;
    await landIfQuiet();
  }

  /// What was spoken to the user in a live conversation, for the agent to read
  /// with the say it led to.
  List<ChatExchange> takeSpoken() {
    final taken = <ChatExchange>[];
    _held.removeWhere((held) {
      if (!held.spoken) return false;
      taken.add(held.exchange);
      return true;
    });
    return taken;
  }

  /// The chat was deleted: there is nowhere to keep them.
  void clear() => _held.clear();

  /// [land], where the room is quiet and its last turn is not one to carry on.
  Future<void> landIfQuiet() async {
    if (_view.isRunning || (_view.chat?.unfinished ?? true)) return;
    await land();
  }

  /// Put what is held on the log, and on screen at once, so what is said next
  /// follows it. A spoken one needs both sides: with nothing heard, the voice
  /// was telling what the agent did, which the chat holds as the agent's
  /// reply. A desktop-control one with nothing heard lands as a reply alone,
  /// being what Cephalon did after a hand-off.
  Future<void> land() async {
    final chat = _view.chat;
    if (_held.isEmpty || _view.isClosed || chat == null) return;
    final exchanges = [
      for (final (:exchange, :spoken) in _takeAll())
        if (exchange.said.isNotEmpty && (exchange.heard.isNotEmpty || !spoken))
          _answered(
            _floor.stamped(_compose(exchange.heard, spoken: spoken)),
            exchange.said,
          ),
    ];
    if (exchanges.isEmpty) return;
    await _floor.landAnswered(exchanges);
    if (chat.messages.isNotEmpty) return;
    final opening = exchanges.map((e) => e.say).nonNulls.firstOrNull;
    if (opening != null) _firstSaid(opening.plainText);
  }

  List<({ChatExchange exchange, bool spoken})> _takeAll() {
    final taken = [..._held];
    _held.clear();
    return taken;
  }

  /// [say], where anything was said, and the answer, by whoever would have
  /// answered.
  ({Message? say, Message reply}) _answered(Message say, String answer) => (
    say: say.plainText.isEmpty ? null : say,
    reply: Message(
      id: _newId(),
      role: MessageRole.assistant,
      createdAt: DateTime.now(),
      author: say.addressees.firstOrNull,
      parts: [MessagePart.text(text: answer)],
    ),
  );
}
