import "package:entoli_app/data/sync/signaling/reconnect_token.dart";
import "package:entoli_app/data/sync/signaling/relay_signaler.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("a reconnect token is not the relay room it came from", () {
    const psk = "a-pairing-secret";
    final token = ReconnectToken.of(psk);

    expect(token, matches(RegExp(r"^[a-z0-9_-]{16}$")));
    expect(token, isNot(contains(psk)));
    expect(token, isNot(RelaySignaler.roomFor(psk)));
    expect(token, ReconnectToken.of(psk));
    expect(token, isNot(ReconnectToken.of("another-secret")));
  });
}
