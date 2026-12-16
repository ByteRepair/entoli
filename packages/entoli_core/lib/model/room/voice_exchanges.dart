import "../models.dart";
import "floor.dart";
import "loading.dart";
import "room_host.dart";
import "room_view.dart";

/// What the user and the voice of a live conversation say to each other with
/// no turn. Kept as messages of the chat once they part no reply from its
/// turn, and take no place from one Continue could carry on: that is offered
/// only on the chat's last message. Held until then.
final class VoiceExchanges {
  VoiceExchanges(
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
  final Message Function(String said) _compose;
  final String Function() _newId;

  /// See [RoomHost.firstSaid]: a chat can open on an exchange.
  final void Function(String text) _firstSaid;

  final _held = <VoiceExchange>[];

  /// Something is held, which goes with the room.
  bool get isHolding => _held.isNotEmpty;

  Future<void> add(VoiceExchange exchange) async {
    _held.add(exchange);
    await _loading.done;
    await landIfQuiet();
  }

  /// What is held, for the agent to read with the say it led to.
  List<VoiceExchange> take() {
    final taken = [..._held];
    _held.clear();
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
  /// follows it. Only what has both sides: with nothing heard, the voice was
  /// telling what the agent did, which the chat holds as the agent's reply.
  Future<void> land() async {
    final chat = _view.chat;
    if (_held.isEmpty || _view.isClosed || chat == null) return;
    final exchanges = [
      for (final VoiceExchange(:heard, :said) in take())
        if (heard.isNotEmpty && said.isNotEmpty)
          _answered(_floor.stamped(_compose(heard)), said),
    ];
    if (exchanges.isEmpty) return;
    await _floor.landAnswered(exchanges);
    if (chat.messages.isEmpty) _firstSaid(exchanges.first.say.plainText);
  }

  /// [say] and the voice's answer, by whoever would have answered.
  ({Message say, Message reply}) _answered(Message say, String answer) => (
    say: say,
    reply: Message(
      id: _newId(),
      role: MessageRole.assistant,
      createdAt: DateTime.now(),
      author: say.addressees.firstOrNull,
      parts: [MessagePart.text(text: answer)],
    ),
  );
}
