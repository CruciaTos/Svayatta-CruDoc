/// The patient report's wording, in everyday words.
///
/// Fixed sentences on purpose: nothing here is translated by a machine at the
/// time of printing, so a patient never reads a sentence no dentist has seen.
library;

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';

enum ReportLanguage {
  english('English'),
  marathi('मराठी'),
  hindi('हिन्दी');

  const ReportLanguage(this.label);

  /// Its own name for itself.
  final String label;

  ReportWords get words => switch (this) {
    ReportLanguage.english => _english,
    ReportLanguage.marathi => _marathi,
    ReportLanguage.hindi => _hindi,
  };
}

/// What was found, for one tooth and for several, and what may follow.
typedef ConditionWords = ({String one, String many, String wait});

class ReportWords {
  const ReportWords({
    required this.heading,
    required this.found,
    required this.suggest,
    required this.wait,
    required this.cost,
    required this.total,
    required this.unpriced,
    required this.countedAbove,
    required this.note,
    required this.askDentist,
    required this.footer,
    required this.generalCare,
    required this.message,
    required this.teethCount,
    required this.toothName,
    this.several,
    required this.conditions,
    required this.treatments,
  });

  final String heading;
  final String found;
  final String suggest;
  final String wait;
  final String cost;
  final String total;
  final String unpriced;
  final String countedAbove;
  final String note;

  /// Said when a problem has no plan yet.
  final String askDentist;
  final String footer;

  /// The title of planned work that is not on any one tooth.
  final String generalCare;

  /// Sent with the PDF. Says nothing about what is wrong: family may see it.
  final String Function(String name, String clinic) message;
  final String Function(int count) teethCount;
  final String Function({
    required bool upper,
    required bool left,
    required int position,
    required bool milk,
  })
  toothName;

  /// A tooth's name when it stands for several teeth in the same place; null
  /// where the language needs each one named.
  final String Function(String name)? several;
  final Map<ToothCondition, ConditionWords> conditions;

  /// By [ReportWork.type].
  final Map<String, String> treatments;

  /// "Lower left back tooth (36)"; many teeth are counted instead of named.
  String title(List<String> teeth, ToothNumbering numbering) {
    if (teeth.isEmpty) return generalCare;
    final numbers = teeth.map((t) => toothLabel(t, numbering));
    if (teeth.length > 3) {
      return '${teethCount(teeth.length)} (${numbers.join(', ')})';
    }
    final several = this.several;
    if (several != null &&
        teeth.length > 1 &&
        {for (final t in teeth) nameOf(t)}.length == 1) {
      return '${several(nameOf(teeth.first))} (${numbers.join(', ')})';
    }
    return [
      for (final t in teeth) '${nameOf(t)} (${toothLabel(t, numbering)})',
    ].join(', ');
  }

  String nameOf(String tooth) {
    final q = tooth.length == 2 ? int.tryParse(tooth[0]) : null;
    final n = tooth.length == 2 ? int.tryParse(tooth[1]) : null;
    if (q == null || n == null || q < 1 || q > 8) return teethCount(1);
    final quadrant = q > 4 ? q - 4 : q;
    return toothName(
      upper: quadrant <= 2,
      left: quadrant == 2 || quadrant == 3,
      position: n,
      milk: q > 4,
    );
  }
}

String _greeting(String hello, String name) =>
    name.trim().isEmpty ? '$hello,' : '$hello ${name.trim()},';

final _english = ReportWords(
  heading: 'Your dental report',
  found: 'What we found',
  suggest: 'What we suggest',
  wait: 'If you wait',
  cost: 'Cost',
  total: 'Estimated total',
  unpriced: 'Some treatments here are not in the total.',
  countedAbove: 'counted above',
  note: 'From your dentist',
  askDentist: 'Talk to your dentist about what to do next.',
  footer:
      'This is a simple summary of your check-up, not your full record. '
      'Left and right mean your own left and right. Costs are estimates and '
      'can change. Please ask your dentist about anything that is not clear.',
  generalCare: 'Other treatment',
  message: (name, clinic) =>
      '${_greeting('Hello', name)} here is your dental report'
      '${clinic.isEmpty ? '' : ' from $clinic'}.',
  teethCount: (n) => n == 1 ? '1 tooth' : '$n teeth',
  toothName:
      ({
        required bool upper,
        required bool left,
        required int position,
        required bool milk,
      }) {
        final kind = switch (position) {
          1 || 2 => 'front',
          3 => 'pointed',
          4 || 5 when !milk => 'small back',
          8 => 'wisdom',
          _ => 'back',
        };
        return '${upper ? 'Upper' : 'Lower'} ${left ? 'left' : 'right'} $kind '
            '${milk ? 'milk ' : ''}tooth';
      },
  several: (name) => name.replaceFirst('tooth', 'teeth'),
  conditions: const {
    ToothCondition.caries: (
      one: 'There is decay (a cavity) in this tooth.',
      many: 'There is decay (cavities) in these teeth.',
      wait:
          'The decay can go deeper, cause pain and reach the nerve of the '
          'tooth.',
    ),
    ToothCondition.fractured: (
      one: 'This tooth is cracked or broken.',
      many: 'These teeth are cracked or broken.',
      wait: 'The crack can grow, and the tooth may hurt or break further.',
    ),
    ToothCondition.impacted: (
      one:
          'This tooth is stuck in the gum or bone and has not come out '
          'properly.',
      many:
          'These teeth are stuck in the gum or bone and have not come out '
          'properly.',
      wait:
          'Some stuck teeth cause no trouble. Others can cause pain, swelling '
          'or harm to the tooth beside them.',
    ),
    ToothCondition.boneLoss: (
      one: 'There is less bone holding this tooth than there should be.',
      many: 'There is less bone holding these teeth than there should be.',
      wait: 'Over time, teeth can become loose.',
    ),
    ToothCondition.periapicalLesion: (
      one:
          'There is a problem at the tip of this tooth\'s root. Most often '
          'this is an infection.',
      many:
          'There is a problem at the tips of the roots of these teeth. Most '
          'often this is an infection.',
      wait:
          'An infection can spread and cause pain or swelling, and the tooth '
          'may be lost.',
    ),
    ToothCondition.missing: (
      one: 'There is no tooth here.',
      many: 'There are no teeth here.',
      wait:
          'The teeth beside the gap can slowly lean into it, and chewing on '
          'that side can be harder.',
    ),
  },
  treatments: const {
    'filling':
        'A filling: the damaged part is cleaned out and the tooth is closed '
        'with a strong material.',
    'rct':
        'A root canal: the inside of the tooth is cleaned and sealed, which '
        'can often save the tooth.',
    'crown':
        'A cap (crown): a cover that protects the tooth and gives back its '
        'shape.',
    'extraction': 'Taking the tooth out, after the area is numbed.',
    'bridge':
        'A bridge: fixed teeth that fill the gap, held by the teeth beside '
        'it.',
    'implant':
        'An implant: a small metal screw placed in the jaw bone to hold a new '
        'tooth.',
    'scaling':
        'Cleaning (scaling): removes the hard layer that brushing cannot.',
    'deepClean':
        'Deep cleaning: the part below the gums is cleaned so the gums can '
        'heal.',
    'flapSurgery':
        'Gum surgery: the gum is gently lifted, the roots are cleaned, and '
        'the gum is stitched back.',
    'gumGraft':
        'A gum graft: healthy gum is placed where the gum has gone down.',
    'braces': 'Braces: they slowly move the teeth into a better position.',
    'aligners':
        'Clear aligners: see-through trays that slowly move the teeth into a '
        'better position.',
    'veneer':
        'A veneer: a thin cover on the front of the tooth that improves how '
        'it looks.',
    'sealant':
        'A sealant: a thin coating over the grooves of the tooth that helps '
        'to stop decay.',
    'whitening': 'Whitening: makes the teeth lighter in colour.',
    'bonding':
        'Bonding: tooth-coloured material that repairs or reshapes the tooth.',
  },
);

final _marathi = ReportWords(
  heading: 'तुमच्या दातांचा अहवाल',
  found: 'काय आढळले',
  suggest: 'आमचा सल्ला',
  wait: 'उपचार न केल्यास',
  cost: 'खर्च',
  total: 'एकूण अंदाजे खर्च',
  unpriced: 'यातील काही उपचारांचा खर्च एकूण रकमेत धरलेला नाही.',
  countedAbove: 'वर धरला आहे',
  note: 'तुमच्या डॉक्टरांकडून',
  askDentist: 'पुढे काय करायचे याबद्दल तुमच्या डॉक्टरांशी बोला.',
  footer:
      'हा तुमच्या तपासणीचा सोप्या भाषेतील सारांश आहे, संपूर्ण नोंद नाही. '
      'डावी आणि उजवी म्हणजे तुमची स्वतःची डावी आणि उजवी बाजू. खर्च अंदाजे '
      'आहे आणि बदलू शकतो. काही समजले नसेल तर तुमच्या डॉक्टरांना विचारा.',
  generalCare: 'इतर उपचार',
  message: (name, clinic) =>
      '${_greeting('नमस्कार', name)} हा तुमच्या दातांचा अहवाल आहे.'
      '${clinic.isEmpty ? '' : '\n$clinic'}',
  teethCount: (n) => '$n दात',
  toothName:
      ({
        required bool upper,
        required bool left,
        required int position,
        required bool milk,
      }) {
        final side =
            '${upper ? 'वर' : 'खाली'} ${left ? 'डाव्या' : 'उजव्या'} बाजूचा';
        final sideF =
            '${upper ? 'वर' : 'खाली'} ${left ? 'डाव्या' : 'उजव्या'} बाजूची';
        return switch (position) {
          1 || 2 => '$side समोरचा ${milk ? 'दुधाचा ' : ''}दात',
          3 => '$side ${milk ? 'दुधाचा ' : ''}सुळा',
          4 || 5 when !milk => '$sideF छोटी दाढ',
          8 => '$sideF अक्कलदाढ',
          _ => '$sideF ${milk ? 'दुधाची ' : ''}दाढ',
        };
      },
  conditions: const {
    ToothCondition.caries: (
      one: 'हा दात किडला आहे.',
      many: 'हे दात किडले आहेत.',
      wait:
          'कीड आणखी खोल जाऊ शकते, दात दुखू शकतो आणि कीड दाताच्या नसेपर्यंत '
          'पोहोचू शकते.',
    ),
    ToothCondition.fractured: (
      one: 'या दाताला तडा गेला आहे किंवा तो तुटला आहे.',
      many: 'या दातांना तडे गेले आहेत किंवा ते तुटले आहेत.',
      wait: 'तडा वाढू शकतो आणि दात दुखू शकतो किंवा आणखी तुटू शकतो.',
    ),
    ToothCondition.impacted: (
      one: 'हा दात हिरडीत किंवा हाडात अडकला आहे आणि नीट बाहेर आलेला नाही.',
      many: 'हे दात हिरडीत किंवा हाडात अडकले आहेत आणि नीट बाहेर आलेले नाहीत.',
      wait:
          'काही अडकलेल्या दातांचा त्रास होत नाही. काहींमुळे दुखणे, सूज किंवा '
          'शेजारच्या दाताला इजा होऊ शकते.',
    ),
    ToothCondition.boneLoss: (
      one: 'या दाताला आधार देणारे हाड कमी झाले आहे.',
      many: 'या दातांना आधार देणारे हाड कमी झाले आहे.',
      wait: 'काही काळाने दात हलू लागू शकतात.',
    ),
    ToothCondition.periapicalLesion: (
      one:
          'या दाताच्या मुळाच्या टोकाशी समस्या आहे. बहुतेक वेळा हा संसर्ग '
          '(इन्फेक्शन) असतो.',
      many:
          'या दातांच्या मुळांच्या टोकाशी समस्या आहे. बहुतेक वेळा हा संसर्ग '
          '(इन्फेक्शन) असतो.',
      wait:
          'संसर्ग पसरू शकतो, दुखू शकते किंवा सूज येऊ शकते आणि दात गमवावा '
          'लागू शकतो.',
    ),
    ToothCondition.missing: (
      one: 'येथे दात नाही.',
      many: 'येथे दात नाहीत.',
      wait:
          'शेजारचे दात हळूहळू रिकाम्या जागेकडे झुकू शकतात आणि त्या बाजूने '
          'चावणे कठीण होऊ शकते.',
    ),
  },
  treatments: const {
    'filling':
        'फिलिंग: दाताचा खराब झालेला भाग साफ करून तो मजबूत पदार्थाने भरला '
        'जातो.',
    'rct':
        'रूट कॅनाल: दाताचा आतील भाग साफ करून बंद केला जातो. त्यामुळे अनेकदा '
        'दात वाचवता येतो.',
    'crown':
        'कॅप (क्राउन): दाताचे संरक्षण करणारे आणि त्याला पुन्हा आकार देणारे '
        'आवरण.',
    'extraction': 'दात काढणे: जागा बधिर करून दात काढला जातो.',
    'bridge':
        'ब्रिज: रिकाम्या जागी बसवलेले पक्के दात, जे शेजारच्या दातांच्या '
        'आधाराने राहतात.',
    'implant':
        'इम्प्लांट: जबड्याच्या हाडात बसवलेला छोटा धातूचा स्क्रू, ज्यावर नवीन '
        'दात बसवला जातो.',
    'scaling': 'दातांची सफाई (स्केलिंग): ब्रशने न निघणारा कडक थर काढला जातो.',
    'deepClean':
        'खोल सफाई: हिरड्यांखालचा भाग साफ केला जातो, म्हणजे हिरड्या बऱ्या होऊ '
        'शकतात.',
    'flapSurgery':
        'हिरड्यांची शस्त्रक्रिया: हिरडी हळूच उचलून मुळे साफ केली जातात आणि '
        'मग टाके घातले जातात.',
    'gumGraft':
        'हिरडीचे रोपण: जिथे हिरडी खाली गेली आहे तिथे निरोगी हिरडी लावली '
        'जाते.',
    'braces': 'ब्रेसेस: दात हळूहळू योग्य जागी आणतात.',
    'aligners':
        'क्लिअर अलाइनर्स: पारदर्शक ट्रे, जे दात हळूहळू योग्य जागी आणतात.',
    'veneer':
        'व्हेनियर: दाताच्या पुढच्या बाजूला लावलेले पातळ आवरण, ज्यामुळे दात '
        'चांगला दिसतो.',
    'sealant':
        'सीलंट: दाताच्या खाचांवर लावलेला पातळ थर, जो कीड रोखण्यास मदत करतो.',
    'whitening': 'व्हाइटनिंग: दातांचा रंग उजळ केला जातो.',
    'bonding':
        'बाँडिंग: दाताच्या रंगाच्या पदार्थाने दात दुरुस्त केला जातो किंवा '
        'त्याला आकार दिला जातो.',
  },
);

final _hindi = ReportWords(
  heading: 'आपके दाँतों की रिपोर्ट',
  found: 'क्या मिला',
  suggest: 'हमारी सलाह',
  wait: 'इलाज न कराने पर',
  cost: 'खर्च',
  total: 'कुल अनुमानित खर्च',
  unpriced: 'इनमें से कुछ इलाज का खर्च कुल रकम में नहीं जोड़ा गया है।',
  countedAbove: 'ऊपर जोड़ा गया है',
  note: 'आपके डॉक्टर की ओर से',
  askDentist: 'आगे क्या करना है, इस बारे में अपने डॉक्टर से बात करें।',
  footer:
      'यह आपकी जाँच का आसान भाषा में सारांश है, पूरा रिकॉर्ड नहीं। बायाँ और '
      'दायाँ यानी आपका अपना बायाँ और दायाँ। खर्च अनुमानित है और बदल सकता है। '
      'कुछ समझ न आए तो अपने डॉक्टर से पूछें।',
  generalCare: 'अन्य इलाज',
  message: (name, clinic) =>
      '${_greeting('नमस्ते', name)} यह आपके दाँतों की रिपोर्ट है।'
      '${clinic.isEmpty ? '' : '\n$clinic'}',
  teethCount: (n) => '$n दाँत',
  toothName:
      ({
        required bool upper,
        required bool left,
        required int position,
        required bool milk,
      }) {
        final side = '${upper ? 'ऊपर' : 'नीचे'} ${left ? 'बाईं' : 'दाईं'} ओर';
        return switch (position) {
          1 || 2 => '$side सामने का ${milk ? 'दूध का ' : ''}दाँत',
          3 => '$side का नुकीला ${milk ? 'दूध का ' : ''}दाँत',
          4 || 5 when !milk => '$side की छोटी दाढ़',
          8 => '$side की अक्ल दाढ़',
          _ => '$side की ${milk ? 'दूध की ' : ''}दाढ़',
        };
      },
  conditions: const {
    ToothCondition.caries: (
      one: 'इस दाँत में सड़न (कीड़ा) है।',
      many: 'इन दाँतों में सड़न (कीड़ा) है।',
      wait:
          'सड़न और गहरी हो सकती है, दर्द हो सकता है और यह दाँत की नस तक पहुँच '
          'सकती है।',
    ),
    ToothCondition.fractured: (
      one: 'इस दाँत में दरार है या यह टूटा हुआ है।',
      many: 'इन दाँतों में दरार है या ये टूटे हुए हैं।',
      wait:
          'दरार बढ़ सकती है, और दाँत में दर्द हो सकता है या वह और टूट सकता है।',
    ),
    ToothCondition.impacted: (
      one: 'यह दाँत मसूड़े या हड्डी में फँसा है और ठीक से बाहर नहीं आया है।',
      many: 'ये दाँत मसूड़े या हड्डी में फँसे हैं और ठीक से बाहर नहीं आए हैं।',
      wait:
          'कुछ फँसे हुए दाँत परेशानी नहीं करते। कुछ से दर्द, सूजन या पास के '
          'दाँत को नुकसान हो सकता है।',
    ),
    ToothCondition.boneLoss: (
      one: 'इस दाँत को सहारा देने वाली हड्डी कम हो गई है।',
      many: 'इन दाँतों को सहारा देने वाली हड्डी कम हो गई है।',
      wait: 'समय के साथ दाँत हिलने लग सकते हैं।',
    ),
    ToothCondition.periapicalLesion: (
      one:
          'इस दाँत की जड़ के सिरे पर समस्या है। ज़्यादातर यह संक्रमण '
          '(इन्फेक्शन) होता है।',
      many:
          'इन दाँतों की जड़ों के सिरे पर समस्या है। ज़्यादातर यह संक्रमण '
          '(इन्फेक्शन) होता है।',
      wait:
          'संक्रमण फैल सकता है, दर्द या सूजन हो सकती है और दाँत गँवाना पड़ सकता '
          'है।',
    ),
    ToothCondition.missing: (
      one: 'यहाँ दाँत नहीं है।',
      many: 'यहाँ दाँत नहीं हैं।',
      wait:
          'पास के दाँत धीरे-धीरे खाली जगह की ओर झुक सकते हैं और उस तरफ़ से '
          'चबाना मुश्किल हो सकता है।',
    ),
  },
  treatments: const {
    'filling':
        'फिलिंग: दाँत का खराब हिस्सा साफ करके उसे मज़बूत पदार्थ से भरा जाता है।',
    'rct':
        'रूट कैनाल: दाँत को अंदर से साफ करके बंद किया जाता है। इससे अक्सर दाँत '
        'बचाया जा सकता है।',
    'crown': 'कैप (क्राउन): दाँत को बचाने और उसका आकार लौटाने वाला कवर।',
    'extraction': 'दाँत निकालना: जगह को सुन्न करके दाँत निकाला जाता है।',
    'bridge':
        'ब्रिज: खाली जगह पर लगाए गए पक्के दाँत, जो पास के दाँतों के सहारे टिकते '
        'हैं।',
    'implant':
        'इम्प्लांट: जबड़े की हड्डी में लगाया गया छोटा धातु का स्क्रू, जिस पर नया '
        'दाँत लगाया जाता है।',
    'scaling':
        'दाँतों की सफाई (स्केलिंग): ब्रश से न निकलने वाली सख्त परत हटाई जाती '
        'है।',
    'deepClean':
        'गहरी सफाई: मसूड़ों के नीचे का हिस्सा साफ किया जाता है, ताकि मसूड़े ठीक '
        'हो सकें।',
    'flapSurgery':
        'मसूड़ों की सर्जरी: मसूड़े को धीरे से उठाकर जड़ें साफ की जाती हैं और फिर '
        'टाँके लगाए जाते हैं।',
    'gumGraft':
        'मसूड़े का ग्राफ्ट: जहाँ मसूड़ा नीचे चला गया है, वहाँ स्वस्थ मसूड़ा लगाया '
        'जाता है।',
    'braces': 'ब्रेसेस: दाँतों को धीरे-धीरे सही जगह पर लाते हैं।',
    'aligners':
        'क्लियर अलाइनर्स: पारदर्शी ट्रे, जो दाँतों को धीरे-धीरे सही जगह पर लाती '
        'हैं।',
    'veneer':
        'विनियर: दाँत के सामने लगाया गया पतला कवर, जिससे दाँत बेहतर दिखता है।',
    'sealant':
        'सीलेंट: दाँत की दरारों पर लगाई गई पतली परत, जो सड़न रोकने में मदद करती '
        'है।',
    'whitening': 'व्हाइटनिंग: दाँतों का रंग हल्का और साफ किया जाता है।',
    'bonding':
        'बॉन्डिंग: दाँत के रंग के पदार्थ से दाँत को ठीक किया या आकार दिया जाता '
        'है।',
  },
);
