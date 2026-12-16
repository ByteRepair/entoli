import "package:freezed_annotation/freezed_annotation.dart";

part "pull_request.freezed.dart";
part "pull_request.g.dart";

/// In the order of how much is left to do. Closed is closed without being
/// merged.
enum PullRequestState { open, merged, closed }

/// A pull request made from a chat's worktree, as its host last described it.
/// See "A chat's pull requests" in
/// `packages/entoli_app/lib/ui/sidebar/AGENTS.md`.
@freezed
abstract class PullRequest with _$PullRequest {
  const factory PullRequest({
    /// What tells one from another: a number is only its repository's.
    required String url,
    required int number,
    required String title,
    @JsonKey(unknownEnumValue: PullRequestState.closed)
    required PullRequestState state,
    @Default(0) int additions,
    @Default(0) int deletions,
  }) = _PullRequest;

  const PullRequest._();

  factory PullRequest.fromJson(Map<String, dynamic> json) =>
      _$PullRequestFromJson(json);

  bool get isOpen => state == PullRequestState.open;

  /// For good, where a closed one can be opened again.
  bool get isMerged => state == PullRequestState.merged;

  /// `owner/repo`, off `https://<host>/owner/repo/pull/<number>`.
  String get repository => Uri.parse(url).pathSegments.take(2).join("/");
}
