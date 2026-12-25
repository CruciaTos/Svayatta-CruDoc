import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_words.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';
import 'package:flutter_test/flutter_test.dart';

/// Friday.
final _now = DateTime(2026, 12, 25, 10);
final _known = nameSounds(const [
  'Riya Shah',
  'Rahul Patel',
  'Sarla Joshi',
  'Sandhya Rao',
]);
Map<String, String> _names() => _known;

void main() {
  /// Each books Riya for tomorrow at 5 in the evening.
  const bookings = {
    'Hindi': 'रिया को कल शाम 5 बजे book करो',
    'Hindi, English name': 'Riya को कल शाम 5 बजे appointment book करो',
    'Hindi in English letters': 'riya ko kal shaam paanch baje book karo',
    'Marathi': 'रियाची appointment उद्या संध्याकाळी 5 वाजता book कर',
    'Marathi in English letters':
        'Riya chi appointment udya sandhyakali paach vajta book kar',
    'Marathi, joined': 'riyachi appointment udya sandhyakali 5 vajta book kara',
    'Gujarati': 'રિયાની appointment આવતીકાલે સાંજે 5 વાગે book કરો',
    'Punjabi': 'ਰਿਆ ਦੀ appointment ਭਲਕੇ ਸ਼ਾਮ 5 ਵਜੇ book ਕਰੋ',
    'Bengali': 'রিয়ার appointment আগামীকাল সন্ধ্যা 5টায় book করুন',
    'Assamese': 'ৰিয়াৰ appointment কাইলৈ আবেলি ৫ বজাত book কৰক',
    'Odia': 'ରିୟାଙ୍କ appointment ଆସନ୍ତାକାଲି ସନ୍ଧ୍ୟାରେ 5ଟାରେ book କରନ୍ତୁ',
    'Tamil': 'ரியாவுக்கு நாளை மாலை 5 மணிக்கு appointment book பண்ணுங்க',
    'Telugu': 'రియాకి రేపు సాయంత్రం 5 గంటలకు appointment book చేయండి',
    'Kannada': 'ರಿಯಾಗೆ ನಾಳೆ ಸಂಜೆ 5 ಗಂಟೆಗೆ appointment book ಮಾಡಿ',
    'Malayalam': 'റിയക്ക് നാളെ വൈകിട്ട് 5 മണിക്ക് appointment book ചെയ്യൂ',
  };
  for (final MapEntry(key: language, value: said) in bookings.entries) {
    test('books in $language', () {
      final plain = plainSpeech(said, names: _names);
      final cmd = VoiceCommand.parse(plain, _now);
      expect(cmd.intent, VoiceIntent.addAppointment, reason: plain);
      expect(cmd.name, 'riya', reason: plain);
      expect(cmd.date, DateTime(2026, 12, 26), reason: plain);
      expect(cmd.time?.hour, 17, reason: plain);
      expect(cmd.time?.minute, 0, reason: plain);
    });
  }

  test('days', () {
    for (final (said, day) in const [
      ('आज', 25),
      ('उद्या', 26),
      ('परवा', 27),
      ('परसों', 27),
      ('પરમદિવસે', 27),
      ('நாளை மறுநாள்', 27),
      ('ఎల్లుండి', 27),
      ('ನಾಡಿದ್ದು', 27),
      ('മറ്റന്നാൾ', 27),
      ('सोमवारी', 28),
      ('मंगळवारी', 29),
      ('বুধবার', 30),
      ('வியாழக்கிழமை', 31),
      ('శనివారం', 26),
      ('ಭಾನುವಾರ', 27),
      ('വെള്ളിയാഴ്ച', 32),
      ('ਐਤਵਾਰ', 27),
      ('ସୋମବାର', 28),
      ('somvari', 28),
      ('shukrawar', 32),
      ('ellundi', 27),
      ('naalai', 26),
      ('repu', 26),
    ]) {
      final plain = plainSpeech('Riya appointment $said', names: _names);
      final cmd = VoiceCommand.parse(plain, _now);
      expect(cmd.date, DateTime(2026, 12, day), reason: '$said: $plain');
      expect(cmd.name, 'riya', reason: '$said: $plain');
    }
  });

  test('times', () {
    for (final (said, h, m) in const [
      ('सुबह साढ़े 10 बजे', 10, 30),
      ('सकाळी साडेदहा वाजता', 10, 30),
      ('दुपारी सव्वा तीन वाजता', 15, 15),
      ('शाम पौने 6 बजे', 17, 45),
      ('સવારે સાડા 9 વાગે', 9, 30),
      ('সকাল সাড়ে 10টায়', 10, 30),
      ('காலை பத்தரை மணிக்கு', 10, 30),
      ('సాయంత్రం ఐదున్నర గంటలకు', 17, 30),
      ('ಸಂಜೆ ಐದೂವರೆ ಗಂಟೆಗೆ', 17, 30),
      ('रात ९ बजे', 21, 0),
      ('सुबह 10:15 बजे', 10, 15),
      ('sakali sade daha vajta', 10, 30),
    ]) {
      final plain = plainSpeech('Riya appointment कल $said', names: _names);
      final cmd = VoiceCommand.parse(plain, _now);
      expect((cmd.time?.hour, cmd.time?.minute), (h, m), reason: plain);
      expect(cmd.name, 'riya', reason: plain);
    }
  });

  test('a day of the month', () {
    final cmd = VoiceCommand.parse(
      plainSpeech('रिया को 30 तारीख को book करो', names: _names),
      _now,
    );
    expect(cmd.date, DateTime(2026, 12, 30));
    expect(cmd.name, 'riya');
  });

  test('a few days from now', () {
    for (final (said, day) in const [
      ('2 दिन बाद', 27), ('3 दिवसांनी नंतर', 28), ('2 દિવસ પછી', 27), //
      ('5 দিন পরে', 30), ('2 நாள் கழித்து', 27), ('2 రోజుల తర్వాత', 27),
      ('2 din baad', 27),
    ]) {
      final plain = plainSpeech('Riya को appointment $said', names: _names);
      final cmd = VoiceCommand.parse(plain, _now);
      expect(cmd.date, DateTime(2026, 12, day), reason: '$said: $plain');
      expect(cmd.name, 'riya', reason: '$said: $plain');
    }
  });

  test('names keep their own endings, and words that are also names', () {
    String name(String s) =>
        VoiceCommand.parse(plainSpeech(s, names: _names), _now).name;
    expect(name('सरला को कल book करो'), 'sarla');
    expect(name('সন্ধ্যা কে কাল book করুন'), 'sandhya');
    expect(name('ராகுலுக்கு நாளை appointment'), 'rahul');
    // Nobody the clinic knows: spelled out, nothing cut off.
    expect(name('मनीषा को कल book करो'), 'manisha');
    expect(plainSpeech('नवीन को कल book करो'), startsWith('navin'));
    expect(plainSpeech('नवीन patient'), 'new patient');
  });

  test('screen names stay as they are', () {
    for (final s in [
      'dashboard दिखाओ', 'dashboard दाखवा', 'dashboard બતાવો', //
      'dashboard দেখাও', 'dashboard காட்டு', 'dashboard చూపించు',
      'dashboard ತೋರಿಸಿ', 'dashboard കാണിക്കൂ', 'dashboard ਦਿਖਾਓ',
      'dashboard dikhao', 'dashboard dakhav', 'dashboard batavo',
    ]) {
      expect(plainSpeech(s), 'show dashboard', reason: s);
    }
    // The live words, before Sarvam puts the English in English letters.
    for (final s in ['डैशबोर्ड दिखाओ', 'ડેશબોર્ડ બતાવો', 'டாஷ்போர்டு காட்டு']) {
      expect(plainSpeech(s), 'show dashboard', reason: s);
    }
    // The same words as "show today's schedule", so read the same way.
    expect(plainSpeech('आज की schedule दिखाओ'), 'show today schedule');
    expect(plainSpeech('मला उद्याची schedule दाखव'), 'show tomorrow schedule');
    expect(plainSpeech('रिया को अपॉइंटमेंट दो'), 'riya appointment');
    expect(plainSpeech('मला inventory उघडून'), startsWith('inventory'));
  });

  test('screens open from any language', () {
    for (final (said, tab) in const [
      ('dashboard दाखवा', 0), ('inventory திறக்கவும்', 2), //
      ('inventory খুলুন', 2),
      ('schedule બતાવો', 4), ('इन्वेंटरी दिखाओ', 2),
    ]) {
      final gate = FastIntentGate(const [
        GatePhrase('dashboard', 'tab:0', tab: 0, screen: true),
        GatePhrase('inventory', 'tab:2', tab: 2, screen: true),
        GatePhrase('schedule', 'tab:4', tab: 4, screen: true),
      ]);
      final d = gate.observe(plainSpeech(said), endpoint: true);
      expect(d.action, GateAction.act, reason: '$said: ${plainSpeech(said)}');
      expect(d.target, 'tab:$tab', reason: said);
    }
  });

  test('"don\'t" never turns into "do"', () {
    for (final s in ['cancel मत करो', 'cancel करू नको', 'cancel mat karo']) {
      expect(plainSpeech(s), contains('dont cancel'), reason: s);
    }
    for (final s in [
      'रिया का appointment cancel मत करो', //
      'Riya chi appointment cancel karu nako',
      "don't cancel Riya's appointment",
    ]) {
      final cmd = VoiceCommand.parse(plainSpeech(s, names: _names), _now);
      expect(cmd.intent, isNot(VoiceIntent.cancelAppointment), reason: s);
    }
    expect(
      VoiceCommand.parse(
        plainSpeech('रिया का appointment cancel करो'),
        _now,
      ).intent,
      VoiceIntent.cancelAppointment,
    );
    expect(plainSpeech('हाँ'), 'yes');
    expect(plainSpeech('நகர் இல்லை'), isNot('no'));
    expect(plainSpeech('नको'), 'no');
  });

  test('English is left exactly as it was', () {
    for (final s in [
      'Book Riya tomorrow at 5 p.m.', 'La Mer, no kale for Kara Kar', //
      'open Naveen Mani',
      'Book Simran Pannu tomorrow at 5',
      'add 5 paracetamol, 10 mg',
      'show me the dashboard',
      'Note: allergic to dust. Don\'t move Som.', 'is he at 10.30 or not?',
    ]) {
      expect(plainSpeech(s, names: _names), s);
    }
  });

  test('reading a sentence twice changes nothing', () {
    for (final s in bookings.values) {
      final once = plainSpeech(s, names: _names);
      expect(plainSpeech(once, names: _names), once);
    }
  });
}
