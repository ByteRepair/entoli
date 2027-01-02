import "package:flutter/foundation.dart" show ValueListenable;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";

import "../../../../core/l10n/translation.dart";

/// A page to sign in on; whether it was [asked] for, so its callback finishes
/// the sign-in, rather than only printed; and the [code] it asks to be typed,
/// where a device sign-in shows one to check against.
typedef SignInPage = ({Uri url, bool asked, String? code});

/// A provider answering from an account the user signs in to rather than a
/// key: a CLI's program, or a service Entoli signs in to itself. The sign-in
/// dialog and the provider page's account row drive any of them the same way.
abstract interface class AccountProvider {
  LlmProviderConfig get config;

  /// Whose plan answers through it, by the name its user pays for: "Claude",
  /// "ChatGPT".
  String get planName;

  /// What it is, in the words its provider page shows above the sign-in.
  String about(Translations tr);

  /// This provider for [config]: its account is kept by the entry's id.
  AccountProvider withConfig(LlmProviderConfig config);

  Future<bool> signedIn();

  /// Whether it was signed in or not, it is not after.
  Future<void> signOut();

  /// Takes the account away with everything kept for it, for an entry that
  /// is removed.
  Future<void> forget();

  Future<AccountSignIn> startSignIn();

  /// Whether the page a sign-in names always ends in a code to paste back,
  /// rather than finishing the sign-in itself.
  bool get signInNeedsCode;

  /// Whether the sign-in opens its page itself; where not, the app does.
  bool get opensSignInPage;
}

extension AccountTag on AccountProvider {
  /// What a card or a provider row says of whose account answers.
  String tag(Translations tr) => tr.models.usesYourPlanAccount(plan: planName);
}

/// One sign-in, for as long as the user takes over it.
abstract interface class AccountSignIn {
  /// The page to sign in on, null until one is known; it may be replaced by
  /// a better one.
  ValueListenable<SignInPage?> get page;

  /// Whether the page is done with: what it signed in to was taken. [result]
  /// may be a moment behind it.
  Future<bool> get pageDone;

  /// Whether it ended signed in.
  Future<bool> get result;

  /// Why it did not, where it failed: the app's words, or a program's or a
  /// server's own ([Verbatim]).
  Phrase? get failure;

  /// A code the page showed, for a sign-in that asks for one to be pasted.
  void answer(String code);

  /// Stops waiting, and [result] is false.
  Future<void> cancel();
}
