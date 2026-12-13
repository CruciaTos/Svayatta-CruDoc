/// The English words around a command. Pure Dart.
///
/// The fast lane is keyword-only: the name of a screen or place heard (those
/// stay English in every language) is what moves the doctor; any verb in any
/// language beside it is welcome and never lowers the match. What the words
/// mean in full, in any of the languages Sarvam understands, is decided by
/// Sarvam's accurate final, which can correct the fast lane.
///
/// So these few lists are only the guards the local English model can
/// actually hear.
library;

abstract final class VoiceLexicon {
  /// "Go there": open, show, take me to... (single words, as navigation
  /// reads them).
  static const navVerbs = <String>[
    'go',
    'open',
    'show',
    'take',
    'navigate',
    'switch',
    'jump',
    'view',
    'display',
    'bring',
    'pull',
    'visit',
    'see',
    'check',
    'turn',
    'enable',
    'use',
    'filter',
    'list',
  ];

  /// Words that mean the doctor is booking or editing, not moving around.
  static const actionWords = <String>[
    'book',
    'add',
    'new',
    'create',
    'register',
    'fix',
    'reschedule',
    'move',
    'postpone',
    'prepone',
    'shift',
    'push',
    'rebook',
    'cancel',
  ];

  /// "How many appointments...", "what is...": a question, never a command.
  static const questionWords = <String>[
    'how many',
    'how much',
    'how',
    'what',
    'whats',
    'who',
    'whos',
    'when',
    'where',
    'which',
    'is there',
    'are there',
    'do i have',
    'any',
  ];

  /// Do this to a patient or a record: never "go to".
  static const doVerbs = <String>[
    'book',
    'reschedule',
    'rebook',
    'move',
    'postpone',
    'prepone',
    'shift',
    'mark',
    'delete',
    'remove',
    'confirm',
    'send',
    'pay',
    'paid',
    'change',
    'edit',
    'update',
    'save',
  ];

  /// A day or a time: the sentence is about a booking or a record.
  static const dayWords = <String>[
    'today',
    'tomorrow',
    'yesterday',
    'tonight',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
    'morning',
    'afternoon',
    'evening',
    'noon',
    'am',
    'pm',
  ];

  /// Very common short words. Alone they could be said by accident, so they
  /// count as a place only next to a "go there" verb.
  static const needsVerbNouns = <String>{
    'home',
    'today',
    'main',
    'line',
    'store',
    'money',
    'notes',
    'note',
    'setup',
    'records',
    'record',
    'case',
    'slots',
    'slot',
    'token',
    'tokens',
    'waiting',
    'messages',
    'message',
    'aaj ka',
    'overview',
    'dues',
    'setting',
    'about',
    'usage',
    'items',
    'plans',
    'lab',
    'forms',
    'lesions',
    'camps',
    'children',
    'kids',
  };
}
