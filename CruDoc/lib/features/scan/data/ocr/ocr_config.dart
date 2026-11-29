/// Build-time switches for the on-device page readers.
library;

/// Whether the app bundles ML Kit's Devanagari (Hindi, Marathi) reader:
/// `com.google.mlkit:text-recognition-devanagari` in
/// android/app/build.gradle.kts and `GoogleMLKit/TextRecognitionDevanagari`
/// in ios/Podfile. The plugin only compiles against it, so calling it without
/// the Android library crashes the app: set this to false if either goes.
const bool kDevanagariOcrBundled = true;
