import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

class BiometricAuthService {
  BiometricAuthService._();

  static final LocalAuthentication _auth = LocalAuthentication();

  // prevents re-entrant auth calls (Windows Hello is sensitive)
  static bool _inProgress = false;
  static bool? _cachedCanPrompt;
  static DateTime? _cachedAt;

  /// Pre-warm: helps Windows Hello appear faster on first real call.
  static Future<void> warmUp() async {
    try {
      // Just query something lightweight.
      await _auth.isDeviceSupported();
      await _auth.canCheckBiometrics;
      _cachedCanPrompt = await canPromptDeviceAuth(refresh: true);
      _cachedAt = DateTime.now();
    } catch (_) {}
  }

  static bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  static Future<bool> isSupported() async {
    try {
      final supported = await _auth.isDeviceSupported();
      final can = await _auth.canCheckBiometrics;
      return supported || can;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasAvailableBiometrics() async {
    try {
      final list = await _auth.getAvailableBiometrics();
      return list.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> canPromptDeviceAuth({bool refresh = false}) async {
    try {
      final now = DateTime.now();
      if (!refresh &&
          _cachedCanPrompt != null &&
          _cachedAt != null &&
          now.difference(_cachedAt!) < const Duration(minutes: 2)) {
        return _cachedCanPrompt!;
      }
      final supported = await isSupported();
      var canPrompt = supported;
      if (!supported) {
        canPrompt = false;
      } else if (!_isDesktop) {
        // On mobile prefer explicit biometric availability.
        canPrompt = await hasAvailableBiometrics() || supported;
      }
      _cachedCanPrompt = canPrompt;
      _cachedAt = now;
      return canPrompt;
    } catch (_) {
      return false;
    }
  }

  /// Returns true if biometric/OS auth succeeded.
  /// On Windows this triggers Windows Hello.
  static Future<bool> authenticate({required String reason}) async {
    if (_inProgress) return false;
    _inProgress = true;

    try {
      final canPrompt = await canPromptDeviceAuth();
      if (!canPrompt) return false;

      final ok = await _auth.authenticate(
        localizedReason: reason,
        // Windows Hello should be allowed to use platform credentials.
        biometricOnly: !_isDesktop,
        persistAcrossBackgrounding: true,
        sensitiveTransaction: true,
      );
      return ok;
    } catch (_) {
      return false;
    } finally {
      _inProgress = false;
    }
  }

  /// Small helper to avoid "first attempt weirdness" on some platforms.
  static Future<bool> authenticateWithRetry({required String reason}) async {
    final attemptOnce = await authenticate(reason: reason);
    if (attemptOnce) return true;

    // short delay and try again once (kept tiny)
    await Future.delayed(const Duration(milliseconds: 120));
    return authenticate(reason: reason);
  }
}
