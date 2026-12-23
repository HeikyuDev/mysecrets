import 'package:local_auth/local_auth.dart';

/// Port over the platform biometric API. The app layer implements with
/// local_auth; tests use fakes that script the outcome.
abstract class BiometricPort {
  /// True when hardware exists AND at least one biometric is enrolled.
  Future<bool> canUseBiometrics();

  /// Runs the platform biometric prompt. Returns the OS verdict.
  Future<BiometricResult> authenticate({required String reason});
}

enum BiometricResult {
  success,
  failed,
  canceled,
  lockedOut,
  permanentlyUnavailable,
}

class LocalAuthBiometricPort implements BiometricPort {
  final LocalAuthentication _auth;

  LocalAuthBiometricPort({LocalAuthentication? auth})
      : _auth = auth ?? LocalAuthentication();

  @override
  Future<bool> canUseBiometrics() async {
    try {
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<BiometricResult> authenticate({required String reason}) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        sensitiveTransaction: true,
        biometricOnly: true,
      );
      return ok ? BiometricResult.success : BiometricResult.failed;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.timeout ||
        LocalAuthExceptionCode.userRequestedFallback ||
        LocalAuthExceptionCode.authInProgress =>
          BiometricResult.canceled,
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout =>
          BiometricResult.lockedOut,
        _ => BiometricResult.permanentlyUnavailable,
      };
    } catch (_) {
      return BiometricResult.permanentlyUnavailable;
    }
  }
}
