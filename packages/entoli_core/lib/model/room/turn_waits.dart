import "package:collection/collection.dart";

import "../chat_repository.dart";
import "../models.dart";
import "../sub_agents.dart";
import "room_view.dart";
import "turn.dart";

/// What waits on the user — an approval, an answer — for a running turn or
/// for one of the conversation's sub-agents: listed, and answered.
final class TurnWaits {
  TurnWaits(
    this._view,
    this._repo,
    this._chatId,
    this._subAgents,
    this._turns,
  ) {
    _subAgents.approvals.addListener(_listSubAgents);
  }

  /// Where the approvals the sub-agents ask for sit among the turns', which
  /// are keyed by reply.
  static const _subAgentsAsking = "sub-agents";

  final RoomView _view;
  final ChatRepository _repo;
  final String _chatId;
  final ChatSubAgents _subAgents;
  final Turns _turns;

  void dispose() => _subAgents.approvals.removeListener(_listSubAgents);

  void _listSubAgents() {
    if (_view.isClosed) return;
    final asked = _subAgents.approvals.value;
    final others = {..._view.state.approvals}..remove(_subAgentsAsking);
    _view.show(
      _view.state.copyWith(
        approvals: {...others, if (asked.isNotEmpty) _subAgentsAsking: asked},
      ),
    );
  }

  /// Answer a banner. The turn it belongs to is read before the approval
  /// leaves the view state, so the turn's record says what was answered.
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) async {
    // The sub-agent's room answers its own, and the list it is in follows.
    if (await _subAgents.respondApproval(approvalId, r, approval: approval)) {
      return;
    }
    await _repo.respondApproval(_chatId, approvalId, r, approval: approval);
    final state = _view.state;
    final asking = state.approvals.entries.firstWhereOrNull(
      (e) => e.value.any((a) => a.id == approvalId),
    );
    if (asking != null) _turns[asking.key]?.recordApproval(approvalId, r.name);
    _view.show(
      state.copyWith(
        approvals: {
          for (final MapEntry(:key, :value) in state.approvals.entries)
            key: [...value.where((a) => a.id != approvalId)],
        },
      ),
    );
  }

  /// Answer a request the panel was showing. One entry per question it held,
  /// null where nothing was picked.
  Future<void> answerQuestions(String requestId, List<String?> answers) async {
    await _repo.respondQuestions(_chatId, requestId, answers);
    final state = _view.state;
    _view.show(
      state.copyWith(
        questions: {
          for (final MapEntry(:key, :value) in state.questions.entries)
            key: [...value.where((q) => q.id != requestId)],
        },
      ),
    );
  }
}
