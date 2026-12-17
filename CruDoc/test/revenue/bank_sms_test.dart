import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/revenue/data/payment_sms.dart';
import 'package:doctor_management_app/features/revenue/data/unconfirmed_payments.dart';
import 'package:doctor_management_app/features/revenue/presentation/bank_sms_watcher.dart';

void main() {
  group('parseBankCredit', () {
    const refNo = '634512345678';
    final cases =
        <({String name, String sender, String body, int? paise, String? ref})>[
          (
            name: 'HDFC credit with UPI ref',
            sender: 'VM-HDFCBK',
            body:
                'HDFC Bank: Rs. 500.00 credited to a/c XXXXXX1234 on 12-12-26 '
                'by UPI/p2a/$refNo/RAMESH. Avl bal Rs. 9,000.00',
            paise: 50000,
            ref: refNo,
          ),
          (
            name: 'HDFC credit without ref',
            sender: 'VM-HDFCBK',
            body:
                'Rs. 300.00 credited to a/c XX1234 on 12-12-26. '
                'Avl Bal Rs. 5,000.00',
            paise: 30000,
            ref: null,
          ),
          (
            name: 'SBI credit with ref, paise',
            sender: 'AD-SBIINB',
            body:
                'Dear UPI user A/C X1234 credited by Rs 1250.50 on 12Dec26 '
                'trf from RAMESH Ref No $refNo -SBI',
            paise: 125050,
            ref: refNo,
          ),
          (
            name: 'ICICI credit with UPI ref, comma amount',
            sender: 'JD-ICICIT',
            body:
                'ICICI Bank Acct XX123 credited with Rs. 2,000.00 on '
                '12-Dec-26 & UPI:$refNo. Call 18002662 for dispute.',
            paise: 200000,
            ref: refNo,
          ),
          (
            name: 'Axis credit, INR, -S suffix',
            sender: 'AX-AXISBK-S',
            body:
                'INR 750.00 credited to A/c no. XX4321 on 12-12-26 06:12:45 '
                'IST. Info- UPI/P2A/$refNo/Suresh. Avl Bal INR 10,000.00 -Axis Bank',
            paise: 75000,
            ref: refNo,
          ),
          (
            name: 'a debit',
            sender: 'VM-HDFCBK',
            body:
                'Rs 500.00 debited from a/c XX1234 on 12-12-26 to VPA '
                'shop@upi UPI Ref $refNo',
            paise: null,
            ref: null,
          ),
          (
            name: 'an OTP',
            sender: 'VM-HDFCBK',
            body:
                '123456 is your OTP for txn of Rs 500.00 at AMAZON. '
                'Do not share.',
            paise: null,
            ref: null,
          ),
          (
            name: 'a promo',
            sender: 'VM-HDFCBK',
            body:
                'Get pre-approved loan up to Rs 5,00,000. Apply now! '
                'Click bit.ly/x',
            paise: null,
            ref: null,
          ),
          (
            name: 'a phone number sender',
            sender: '+919876543210',
            body: 'Rs. 500.00 credited to a/c XX1234 on 12-12-26.',
            paise: null,
            ref: null,
          ),
          (
            name: 'a plain sender is still parsed (asked about later)',
            sender: 'SHOP12',
            body: 'Rs. 500.00 credited to a/c XX1234 on 12-12-26.',
            paise: 50000,
            ref: null,
          ),
        ];
    for (final c in cases) {
      test(c.name, () {
        final got = parseBankCredit(c.sender, c.body);
        expect(got?.paise, c.paise);
        expect(got?.ref, c.ref);
      });
    }
  });

  test('only bank DLT headers are trusted', () {
    for (final ok in [
      'VM-HDFCBK',
      'AD-SBIINB',
      'JD-ICICIT',
      'AX-AXISBK-S',
      'vm-hdfcbk-t',
    ]) {
      expect(isBankHeader(ok), isTrue, reason: ok);
    }
    for (final no in [
      'SHOP12',
      'Mom',
      'HDFCBK',
      '+919876543210',
      'AD-HDFCBK-P',
      'VM-AB',
    ]) {
      expect(isBankHeader(no), isFalse, reason: no);
    }
  });

  group('matching waiting payments', () {
    final qr = DateTime(2026, 12, 12, 10);
    UnconfirmedPayment waiting(String id, {int paise = 50000, DateTime? at}) =>
        UnconfirmedPayment(
          patientId: id,
          patientName: id,
          paise: paise,
          since: at ?? qr,
        );
    BankSms sms({
      int paise = 50000,
      Duration after = const Duration(minutes: 2),
      bool trusted = true,
    }) => (
      paise: paise,
      ref: null,
      key: 'k',
      sent: qr.add(after),
      trusted: trusted,
    );

    test('one payment in time from a bank is recorded unasked', () {
      final c = matchingPayments([waiting('a'), waiting('b', paise: 1)], sms());
      expect(c.map((p) => p.patientId), ['a']);
      expect(canRecordUnasked(c, sms()), isTrue);
    });

    test('two payments of the same amount are never recorded unasked', () {
      final c = matchingPayments([
        waiting('a'),
        waiting('b', at: qr.add(const Duration(minutes: 1))),
      ], sms());
      expect(c.map((p) => p.patientId), ['b', 'a']); // newest first
      expect(canRecordUnasked(c, sms()), isFalse);
    });

    test('a late message or an unknown sender is asked about', () {
      final one = [waiting('a')];
      expect(
        canRecordUnasked(one, sms(after: const Duration(minutes: 9))),
        isFalse,
      );
      expect(canRecordUnasked(one, sms(trusted: false)), isFalse);
    });

    test('other amounts and too old or too early payments do not match', () {
      expect(matchingPayments([waiting('a', paise: 100)], sms()), isEmpty);
      expect(
        matchingPayments([waiting('a')], sms(after: const Duration(days: 2))),
        isEmpty,
      );
      expect(
        matchingPayments([
          waiting('a'),
        ], sms(after: const Duration(minutes: -5))),
        isEmpty,
      );
    });
  });

  group('SMS key', () {
    Map<String, Object> event(
      String body,
      int time, [
      String sender = 'VM-HDFCBK',
    ]) => {'sender': sender, 'body': body, 'time': time};
    const body = 'Rs. 500.00 credited to a/c XX1234 on 12-12-26.';

    test('is the reference when there is one', () {
      final got = PaymentSms.credit(event('$body UPI Ref 634512345678', 1000));
      expect(got.single.key, '634512345678');
    });

    test('differs for the same text at another time, same for a repeat', () {
      final a = PaymentSms.credit(event(body, 1000)).single;
      final b = PaymentSms.credit(event(body, 2000)).single;
      final again = PaymentSms.credit(event(body, 1000)).single;
      expect(a.key, isNot(b.key));
      expect(a.key, again.key);
    });

    test('marks the sender trusted or not', () {
      expect(PaymentSms.credit(event(body, 1)).single.trusted, isTrue);
      expect(
        PaymentSms.credit(event(body, 1, 'SHOP12')).single.trusted,
        isFalse,
      );
    });
  });
}
