import 'package:firebase_ai/firebase_ai.dart' show Schema;

/// An AI model that answers a text prompt with one JSON object, shaped by a
/// [Schema].
abstract interface class JsonModel {
  /// See `GeminiJsonClient.generateJson`.
  Future<Map<String, dynamic>> generateJson({
    required String systemPrompt,
    required String prompt,
    required Schema schema,
    int maxOutputTokens,
    Duration timeout,
    bool quick,
    String feature,
    List<String>? maskNames,
    bool scrub,
  });
}

/// A model's server answered with an error status.
abstract interface class ModelHttpError implements Exception {
  int get statusCode;
}
