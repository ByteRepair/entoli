import "../chat_repository.dart";
import "../integration_request.dart";
import "../models.dart";
import "floor.dart";
import "loading.dart";
import "room_view.dart";

/// The user's answers to what an integration asked for.
final class IntegrationAnswers {
  IntegrationAnswers(this._view, this._repo, this._floor, this._loading);

  final RoomView _view;
  final ChatRepository _repo;
  final Floor _floor;
  final Loading _loading;

  /// Says the user's [answer] to the request [requestId] as the app's
  /// notification, routed like a reaction to the agent that asked. The turn
  /// that asked has ended, so this starts one. A request is answered once: a
  /// second answer says nothing.
  Future<void> say(String requestId, IntegrationAnswer answer) async {
    await _loading.done;
    final chat = _view.chat;
    if (chat == null || integrationAnswered(chat.messages, requestId)) return;
    final found = integrationRequest(chat.messages, requestId);
    if (found == null) return;
    final (reply, request) = found;
    final notice = _repo.composeUserPrompt(
      integrationAnswerNotification(request.label, answer),
      project: chat.state.project,
    );
    await _floor.sayInTurn(
      chat,
      notice.copyWith(
        parts: [
          ...notice.parts,
          MessagePart.integrationAnswer(
            requestId: requestId,
            author: reply.author,
            answer: answer,
          ),
        ],
      ),
    );
  }
}
