import "package:entoli_core/model/log.dart";

/// One step of letting go, which does not keep the next from running.
Future<void> quietly(String what, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    logFailure("cephalon", "could not $what", e);
  }
}
