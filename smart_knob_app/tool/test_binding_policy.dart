import 'dart:io';

import 'package:smart_knob_app/models/binding_policy.dart';

void main() {
  const now = 1000000;
  bool check({
    bool token = true,
    int expires = now + 90 * 86400,
    bool bound = true,
    bool authorized = true,
    bool pairing = false,
  }) => BindingPolicy.needsVerification(
    hasToken: token,
    expiresAt: expires,
    now: now,
    deviceBound: bound,
    localAuthorized: authorized,
    pairingOpen: pairing,
  );
  void expect(bool value, String scenario) {
    if (!value) throw StateError(scenario);
  }

  expect(!check(), 'Normal reconnect must retain the binding');
  expect(check(token: false), 'First phone binds automatically');
  expect(check(expires: now + 86400), 'Renew before expiry');
  expect(
    check(bound: false, authorized: false, pairing: true),
    'Recover when the server accepted binding but the board missed the receipt',
  );
  expect(
    check(authorized: false, pairing: true),
    'A former owner can rebind after physical confirmation',
  );
  expect(
    !check(authorized: false),
    'A revoked phone cannot automatically take over',
  );
  expect(check(expires: 0), 'A rejected cloud session is verified again');
  stdout.writeln('BINDING_RECOVERY_TESTS_PASSED');
}
