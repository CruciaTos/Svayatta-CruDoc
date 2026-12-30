import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/voice/domain/early_action.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_words.dart';

const v = <({int tab, String label})>[
  (tab: DesktopTab.dashboard, label: 'Dashboard'),
  (tab: DesktopTab.appointments, label: 'Schedule'),
  (tab: DesktopTab.patients, label: 'Patients'),
  (tab: DesktopTab.files, label: 'Files'),
  (tab: DesktopTab.inventory, label: 'Inventory'),
  (tab: DesktopTab.revenue, label: 'Revenue'),
  (tab: DesktopTab.settings, label: 'Settings'),
];

/// Opened while the doctor is still speaking, before the final words.
void main() {
  test('screens open from live words in every script', () {
    final missed = <String>[];
    for (final s in [
      'डैशबोर्ड पर जाओ',
      'डॅशबोर्ड उघडा',
      'होम पर चलो',
      'शेड्यूल दिखाओ',
      'शेड्यूल खोलो',
      'शेड्युल दाखवा',
      'अपॉइंटमेंट दिखाओ',
      'अपॉइंटमेंट्स खोलो',
      'अपॉइंटमेंट्स दाखवा',
      'अपॉइन्टमेन्ट खोलो',
      'पेशेंट्स दिखाओ',
      'पेशेंट लिस्ट दिखाओ',
      'मरीज़ दिखाओ',
      'मरीजों की लिस्ट खोलो',
      'रुग्ण दाखवा',
      'रुग्णांची यादी दाखवा',
      'पेशंट्स दाखवा',
      'फाइल्स खोलो',
      'फ़ाइलें दिखाओ',
      'फाईल्स उघडा',
      'इन्वेंटरी खोलो',
      'इन्व्हेंटरी दाखवा',
      'स्टॉक दिखाओ',
      'दवाइयाँ दिखाओ',
      'रेवेन्यू दिखाओ',
      'रेव्हेन्यू दाखवा',
      'कमाई दिखाओ',
      'पेमेंट्स दिखाओ',
      'सेटिंग्स खोलो',
      'सेटिंग उघडा',
      'क्यू दिखाओ',
      'बिलिंग खोलो',
      'इनवॉइस दिखाओ',
      'कैलेंडर खोलो',
      'શેડ્યૂલ બતાવો',
      'એપોઇન્ટમેન્ટ ખોલો',
      'પેશન્ટ બતાવો',
      'દર્દીઓ બતાવો',
      'સેટિંગ્સ ખોલો',
      'રેવન્યુ બતાવો',
      'শিডিউল দেখাও',
      'অ্যাপয়েন্টমেন্ট খোলো',
      'পেশেন্ট দেখাও',
      'রোগীদের তালিকা দেখাও',
      'সেটিংস খোলো',
      'ইনভেন্টরি দেখাও',
      'ஷெட்யூல் காட்டு',
      'அப்பாயின்ட்மென்ட் திற',
      'நோயாளிகள் காட்டு',
      'பேஷண்ட்ஸ் காட்டு',
      'செட்டிங்ஸ் திற',
      'இன்வென்டரி காட்டு',
      'షెడ్యూల్ చూపించు',
      'అపాయింట్మెంట్స్ చూపించు',
      'పేషెంట్స్ చూపించు',
      'సెట్టింగ్స్ తెరువు',
      'ఇన్వెంటరీ చూపించు',
      'ಶೆಡ್ಯೂಲ್ ತೋರಿಸಿ',
      'ಅಪಾಯಿಂಟ್ಮೆಂಟ್ ತೋರಿಸಿ',
      'ಪೇಷೆಂಟ್ ತೋರಿಸಿ',
      'ಸೆಟ್ಟಿಂಗ್ಸ್ ತೆರೆ',
      'ഷെഡ്യൂൾ കാണിക്കൂ',
      'അപ്പോയിന്റ്മെന്റ് തുറക്കൂ',
      'പേഷ്യന്റ്സ് കാണിക്കൂ',
      'ਸ਼ੈਡਿਊਲ ਦਿਖਾਓ',
      'ਮਰੀਜ਼ ਦਿਖਾਓ',
      'ਅਪੌਇੰਟਮੈਂਟ ਖੋਲ੍ਹੋ',
      'ସେଡ୍ୟୁଲ ଦେଖାଅ',
      'ରୋଗୀ ଦେଖାଅ',
      // finals, code mixed
      'appointments पर जाओ',
      'schedule पर जाओ',
      'patients की list दिखाओ',
      'appointments வுக்கு போ',
      'appointments kholo',
      'schedule par jao',
      'patients dikhao',
      'marij dikhao',
      'rugna dakhva',
    ]) {
      final p = EarlyActionPolicy(const [], onPhone: true, visible: v);
      final said = plainSpeech(s);
      final a = p.onTranscript(said, source: 'accurate', isFinal: false);
      // "Show patient" may go on with a name: it opens once the words hold.
      final b = p.onTranscript(
        said,
        source: 'accurate',
        isFinal: false,
        settled: true,
      );
      if (!a.acts && !b.acts) missed.add('$s => $said');
    }
    expect(missed, isEmpty);
  });
}
