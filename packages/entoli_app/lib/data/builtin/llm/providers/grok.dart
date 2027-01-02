import "package:http/http.dart" as http;
import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;
import "package:entoli_core/agent/llm/openai_client.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/provider_logo.dart";

import "../../../../core/l10n/translation.dart";
import "account.dart";
import "xai_account.dart";

/// Grok through xAI's API, signed in to with the user's Grok account rather
/// than a key: Entoli's own requests, its system message alone, where the
/// Grok Build CLI brought its own.
class GrokProvider extends OpenAiCompatibleProvider
    with KeyFree, OfferedByName
    implements AccountProvider {
  GrokProvider([LlmProviderConfig config = preset]) : this.over(config);

  /// With the secrets and HTTP client given rather than the app's: what a
  /// test signs in over.
  GrokProvider.over(LlmProviderConfig config, {this._secrets, this._httpClient})
    : super(config, _terms);

  /// Where every entry's tokens are kept; `main` binds it.
  static AppSecrets? platformSecrets;

  /// Every entry's, so no request or sign-in leaves a client open.
  static final _sharedClient = http.Client();

  final AppSecrets? _secrets;
  final http.Client? _httpClient;

  /// Its own id rather than models.dev's `xai`, which an endpoint added by
  /// hand with a key may carry; `ModelCatalog` reads it as `xai`.
  static const preset = LlmProviderConfig(
    catalogId: "grok",
    name: "Grok",
    api: LlmApi.openai,
    baseUrl: "https://api.x.ai/v1",
    defaultModelId: "grok-4.7",
    defaultLightModelId: "grok-4.20-0309-non-reasoning",
  );

  static const _terms = PresetTerms(
    maker: "xAI",
    prompts: PromptUse.unstated,
    policy: "https://x.ai/legal/privacy-policy",
  );

  XaiAccount get _account => XaiAccount(
    id,
    _secrets ??
        platformSecrets ??
        (throw StateError("GrokProvider.platformSecrets is not bound")),
    _httpClient ?? _sharedClient,
  );

  @override
  ProviderLogo get logo => ProviderLogo.grok;

  @override
  String get planName => "Grok";

  @override
  String get serviceName => "Grok";

  @override
  Phrase get connectHint => Phrase((tr) => tr.devices.signInWithYourGrok);

  @override
  String about(Translations tr) => tr.models.grokAbout;

  @override
  GrokProvider withConfig(LlmProviderConfig config) =>
      GrokProvider.over(config, secrets: _secrets, httpClient: _httpClient);

  /// The key is ignored: an entry of this preset is its account.
  @override
  OpenAiClient client(String? apiKey) => _GrokClient(
    baseUrl: baseUrl,
    reasoningFieldOf: replayedReasoningField,
    httpClient: _account.client(),
  );

  /// What is kept here, with nothing asked of xAI: a spent token is renewed
  /// by the request that needs it.
  @override
  Future<bool> signedIn() async => _account.tokens != null;

  @override
  Future<void> signOut() => _account.signOut();

  @override
  Future<void> forget() => _account.keep(null);

  @override
  Future<AccountSignIn> startSignIn() => XaiSignIn.start(_account);

  @override
  bool get signInNeedsCode => false;

  @override
  bool get opensSignInPage => false;
}

class _GrokClient extends OpenAiClient {
  _GrokClient({
    required super.baseUrl,
    super.reasoningFieldOf,
    super.httpClient,
  });

  /// Signed in, a 403 is xAI refusing what the account's plan covers.
  @override
  LlmException refused(LlmException e) => e.statusCode == 403
      ? LlmException(
          "The account's plan does not cover this: ${e.message}",
          statusCode: 403,
        )
      : e;
}
