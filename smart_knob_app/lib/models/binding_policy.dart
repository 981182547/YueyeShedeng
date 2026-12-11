/// Binding recovery decisions shared by telemetry handling and host tests.
class BindingPolicy {
  static bool needsVerification({
    required bool hasToken,
    required int expiresAt,
    required int now,
    required bool deviceBound,
    required bool localAuthorized,
    required bool pairingOpen,
  }) =>
      !hasToken ||
      expiresAt < now + 7 * 86400 ||
      !deviceBound ||
      (!localAuthorized && pairingOpen);
}
