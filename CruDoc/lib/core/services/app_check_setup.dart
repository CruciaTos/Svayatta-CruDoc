import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';

const String _recaptchaSiteKey = String.fromEnvironment(
  'APP_CHECK_RECAPTCHA_KEY',
);

/// Activates Firebase App Check per platform so gateway calls carry a token.
///
/// Never throws; any activation failure is logged and startup continues.
Future<void> setupAppCheck() async {
  try {
    if (kIsWeb) {
      if (_recaptchaSiteKey.isEmpty) {
        debugPrint(
          '[AppCheck] Skipped on web (APP_CHECK_RECAPTCHA_KEY not set).',
        );
        return;
      }
      await FirebaseAppCheck.instance.activate(
        providerWeb: ReCaptchaV3Provider(_recaptchaSiteKey),
      );
      debugPrint('[AppCheck] Activated on web (reCAPTCHA v3).');
      return;
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        await FirebaseAppCheck.instance.activate(
          providerAndroid: kDebugMode
              ? const AndroidDebugProvider()
              : const AndroidPlayIntegrityProvider(),
        );
        debugPrint(
          '[AppCheck] Activated on Android '
          '(${kDebugMode ? 'debug' : 'playIntegrity'}).',
        );
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        await FirebaseAppCheck.instance.activate(
          providerApple: kDebugMode
              ? const AppleDebugProvider()
              : const AppleAppAttestWithDeviceCheckFallbackProvider(),
        );
        debugPrint(
          '[AppCheck] Activated on ${defaultTargetPlatform.name} '
          '(${kDebugMode ? 'debug' : 'appAttestWithDeviceCheckFallback'}).',
        );
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        debugPrint('[AppCheck] Skipped on ${defaultTargetPlatform.name}.');
    }
  } catch (e) {
    debugPrint('[AppCheck] Activation failed (ignored): $e');
  }
}
