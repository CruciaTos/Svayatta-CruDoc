import 'dart:async';

import 'package:flutter/foundation.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visits_card.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/revenue/data/payment_receipt.dart';
import 'package:doctor_management_app/features/revenue/data/payment_sms.dart';
import 'package:doctor_management_app/features/revenue/data/record_collection.dart';
import 'package:doctor_management_app/features/revenue/data/unconfirmed_payments.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/presentation/collected_tick.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/pay_brand_icons.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Collect payment from one patient, as a sheet over where the doctor was.
/// With [visits] those sessions arrive ticked under their patient; with
/// none, the patient is chosen here.
Future<void> openSessionCollect(
  BuildContext context, {
  String? patientName,
  List<Visit> visits = const [],
}) {
  return showCruSheet<void>(
    context: mobileRoot(context),
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.cru.surface,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) =>
        SessionCollectScreen(patientName: patientName, visits: visits),
  );
}

/// The ways of receiving money that open under their row.
enum _Way { bank, apps }

/// Where the bank's word on a payment stands.
enum _Wait {
  none(''),
  waiting('Waiting for bank SMS…'),
  // Money sent to a UPI ID whose SMS goes to another phone never shows here.
  unconfirmed(
    'Payment not confirmed. No bank SMS in 5 minutes: check the UPI app '
    'the money goes to. Added to suggestions.',
  );

  const _Wait(this.message);
  final String message;
}

/// Other payment apps, by the scheme that opens each.
const _apps = [
  (PayBrand.gpay, 'tez://upi/'),
  (PayBrand.phonepe, 'phonepe://'),
  (PayBrand.paytm, 'paytmmp://'),
  (PayBrand.bhim, 'bhim://'),
];

class SessionCollectScreen extends ConsumerStatefulWidget {
  const SessionCollectScreen({
    super.key,
    this.patientName,
    this.visits = const [],
  });

  /// Null with no [visits]: the patient is chosen on this screen.
  final String? patientName;
  final List<Visit> visits;

  @override
  ConsumerState<SessionCollectScreen> createState() =>
      _SessionCollectScreenState();
}

class _SessionCollectScreenState extends ConsumerState<SessionCollectScreen> {
  static const _motion = Duration(milliseconds: 220);
  static const _rowsShown = 4;
  static const _rowHeight = CruSpace.s32 + CruSpace.s24;

  /// The brand mark beside each way of receiving.
  static const double _tile = 40;

  final _rowsScroll = ScrollController();

  String? _patientId;
  late String _patientName = widget.patientName ?? '';

  /// The patient's unpaid sessions, newest first.
  List<Visit> _sessions = const [];
  final _ticked = <String>{};
  final _amounts = <String, TextEditingController>{};

  /// The one amount when there is no unpaid session.
  final _amount = TextEditingController();
  final _note = TextEditingController();

  /// Whether [_sessions] is everything the patient owes for.
  bool _loading = false;
  bool _loaded = false;

  /// Moves on with each patient, so a late answer for the last one is dropped.
  int _generation = 0;

  _Way? _open;
  bool _saving = false;
  String? _error;

  /// The error came from one of the ways below, so it shows there.
  bool _errorBelow = false;

  /// Sessions already recorded, so a retry only does the rest.
  final _done = <String>{};

  /// What this screen has recorded, over every try.
  var _recorded = 0.0;
  var _recordedCount = 0;

  /// "Confirm from bank SMS" is on, and the listener while it can act.
  bool _smsOn = false;
  StreamSubscription<BankSms>? _sms;

  /// A match is on screen waiting for the doctor's yes.
  bool _confirming = false;

  /// The id of the record this collection was written to. The receipt is
  /// numbered from it, so the paper points back at the ledger.
  String? _receiptRef;

  /// The UPI QR is up, so the bank's SMS can confirm it.
  bool _qrOpen = false;

  /// When the QR or the bank details first went up for this patient, and
  /// whether [unconfirmedAfter] has passed since with no payment recorded.
  DateTime? _askedAt;
  Timer? _askTimer;
  bool _unconfirmed = false;

  /// What the QR card says under the amount.
  final _wait = ValueNotifier<_Wait>(_Wait.none);

  static String _plain(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static String _charged(Visit v) =>
      (v.amountCharged ?? 0) > 0 ? _plain(v.amountCharged!) : '';

  static bool _owes(Visit v) =>
      !v.isPaid &&
      v.status != VisitStatus.cancelled &&
      v.status != VisitStatus.missed;

  @override
  void initState() {
    super.initState();
    PaymentSms.isOn().then((on) {
      if (mounted && on) setState(() => _smsOn = true);
    });
    if (widget.visits.isNotEmpty) {
      _patientId = widget.visits.first.patientId;
      _addSessions(widget.visits);
      _ticked.addAll([for (final v in widget.visits) v.id]);
      _fillFromDues(widget.visits);
      _loadSessions();
    }
  }

  @override
  void dispose() {
    _sms?.cancel();
    _askTimer?.cancel();
    _wait.dispose();
    _rowsScroll.dispose();
    for (final c in _amounts.values) {
      c.dispose();
    }
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _addSessions(List<Visit> more) {
    for (final v in more) {
      _amounts[v.id] = TextEditingController(text: _charged(v));
    }
    _sessions = [..._sessions, ...more]
      ..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
  }

  Future<void> _loadSessions() async {
    final id = _patientId!;
    final generation = _generation;
    _loading = true;
    try {
      final all = await ref
          .read(visitRepositoryProvider)
          .watchVisitsForPatient(id)
          .first
          .timeout(const Duration(seconds: 10));
      if (!mounted || generation != _generation) return;
      final more = [
        for (final v in all)
          if (_owes(v) && !_amounts.containsKey(v.id)) v,
      ];
      setState(() {
        _addSessions(more);
        _loading = false;
        _loaded = true;
      });
      await _fillFromDues(more);
    } catch (e) {
      debugPrint('unpaid sessions load failed: $e');
      if (!mounted || generation != _generation) return;
      setState(() => _loading = false);
    }
  }

  void _reload() {
    _loadSessions(); // Marks itself loading before it first waits.
    setState(() {});
  }

  /// A session with a pending due starts on that amount.
  Future<void> _fillFromDues(List<Visit> visits) async {
    final revenue = ref.read(revenueRepositoryProvider);
    final generation = _generation;
    for (final v in visits) {
      final due = await revenue.getPendingPaymentForVisit(v.id);
      if (!mounted || generation != _generation) return;
      final field = _amounts[v.id]!;
      // The due wins over the visit's own figure, never over typing.
      if (due != null && field.text == _charged(v)) {
        setState(() => field.text = _plain(due.amount));
      }
    }
  }

  Future<void> _choosePatient() async {
    if (_saving) return;
    final patient = await showPatientPickerDialog(
      context,
      title: 'Collect from',
    );
    if (patient == null || !mounted || _saving || patient.id == _patientId) {
      return;
    }
    for (final c in _amounts.values) {
      c.dispose();
    }
    setState(() {
      _generation++;
      _patientId = patient.id;
      _patientName = patient.fullName;
      _sessions = const [];
      _amounts.clear();
      _ticked.clear();
      _done.clear();
      _amount.clear();
      _note.clear();
      _recorded = 0;
      _recordedCount = 0;
      _loaded = false;
      _error = null;
      _stopAsking();
    });
    _reload();
  }

  static double _value(TextEditingController field) =>
      double.tryParse(field.text.trim()) ?? 0;

  /// Nothing owed for: one amount, one ordinary income entry.
  bool get _single => _loaded && _sessions.isEmpty;

  /// Ticked sessions still to be recorded.
  List<Visit> get _chosen => [
    for (final v in _sessions)
      if (_ticked.contains(v.id) && !_done.contains(v.id)) v,
  ];

  double get _total => _single
      ? _value(_amount)
      : _chosen.fold(0, (sum, v) => sum + _value(_amounts[v.id]!));

  bool get _ready => _single
      ? _value(_amount) > 0
      : _chosen.isNotEmpty && _chosen.every((v) => _value(_amounts[v.id]!) > 0);

  void _fail(String? message, {bool below = true}) => setState(() {
    _error = message;
    _errorBelow = below;
  });

  /// The QR card for the clinic's UPI IDs, made on the phone from each ID
  /// (with the amount when one is entered). "Received" records it as UPI.
  Future<void> _showUpiQr(ClinicDocSettings s, int index) async {
    final payee = s.upiName.trim().isNotEmpty
        ? s.upiName.trim()
        : s.name.trim();
    // The total of the sessions ticked above (or the amount typed), so the
    // patient's app opens with it filled in.
    final amount = _total > 0 ? _total : null;
    // Only an open that began the 5 minutes can take them back.
    final began = _askedAt == null;
    final opened = DateTime.now();
    _startAsking();
    setState(() => _qrOpen = true);
    final (_UpiQrChoice, int)? choice;
    try {
      choice = await showDialog<(_UpiQrChoice, int)>(
        context: context,
        builder: (_) => _UpiQrCard(
          payee: payee,
          upiIds: s.upiIds,
          initial: index,
          amount: amount,
          canReceive: _ready,
          wait: _wait,
          patientName: _patientName,
          patientId: _patientId,
          askedAt: _askedAt,
          uriFor: (id) => buildUpiUri(
            upiId: id,
            payeeName: payee,
            amount: amount,
            note: _single ? 'Payment' : 'Sessions',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _qrOpen = false);
    }
    // Closed within 7 seconds: opened by mistake (wrong patient or
    // sessions), so the 5 minutes and the suggestion are dropped. Not when
    // the bank SMS closed it.
    if (mounted &&
        choice == null &&
        began &&
        !_confirming &&
        DateTime.now().difference(opened) < const Duration(seconds: 7)) {
      final patientId = _patientId;
      setState(_stopAsking);
      if (patientId != null) {
        unawaited(
          ref.read(unconfirmedPaymentsProvider.notifier).settled(patientId),
        );
      }
    }
    if (!mounted || choice == null) return;
    switch (choice.$1) {
      case _UpiQrChoice.received:
        await _collect(PaymentMode.upi);
      case _UpiQrChoice.change:
        await _editUpi(s, choice.$2);
      case _UpiQrChoice.remove:
        await _saveUpiIds([...s.upiIds]..removeAt(choice.$2));
    }
  }

  /// Adds (at the end) or changes the UPI ID at [index].
  Future<void> _editUpi(ClinicDocSettings settings, int index) async {
    final ids = [...settings.upiIds];
    final upi = await showDialog<String>(
      context: context,
      builder: (_) => _UpiDialog(initial: index < ids.length ? ids[index] : ''),
    );
    if (upi == null || !mounted) return;
    index < ids.length ? ids[index] = upi : ids.add(upi);
    await _saveUpiIds(ids);
  }

  /// Up to three, in order, so removing one moves the rest up.
  Future<void> _saveUpiIds(List<String> ids) async {
    String at(int i) => i < ids.length ? ids[i] : '';
    try {
      await DocRepository.instance.savePaymentFields({
        'upiId': at(0),
        'upiId2': at(1),
        'upiId3': at(2),
      });
    } catch (e) {
      debugPrint('UPI ID save failed: $e');
      if (mounted) _fail("Couldn't save. Ask the clinic owner to.");
    }
  }

  Future<void> _openApp(String name, String scheme) async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(scheme),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (mounted) _fail(opened ? null : "$name isn't on this phone.");
  }

  /// Listens for the bank's SMS only while one could confirm this collection.
  void _listenForSms(bool want) {
    if (want == (_sms != null)) return;
    if (!want) {
      _sms!.cancel();
      _sms = null;
      return;
    }
    final since = DateTime.now();
    _sms = PaymentSms.credits().listen(
      (sms) => _onSms(sms, since),
      onError: (Object e) => debugPrint('payment SMS failed: $e'),
    );
  }

  /// The QR or the bank details went up: remembered, so a payment nobody
  /// confirms within [unconfirmedAfter] becomes a suggestion, even if this
  /// screen is closed first.
  void _startAsking() {
    final patientId = _patientId;
    if (patientId == null || !_ready) return;
    final since = _askedAt ??= DateTime.now();
    unawaited(
      ref
          .read(unconfirmedPaymentsProvider.notifier)
          .asked(
            UnconfirmedPayment(
              patientId: patientId,
              patientName: _patientName,
              paise: (_total * 100).round(),
              since: since,
              single: _single,
              sessions: {
                for (final v in _chosen) v.id: _value(_amounts[v.id]!),
              },
              note: _note.text.trim(),
            ),
          ),
    );
    if (_askTimer != null || _unconfirmed) return;
    final left = unconfirmedAfter - DateTime.now().difference(since);
    _askTimer = Timer(left.isNegative ? Duration.zero : left, () {
      if (mounted) setState(() => _unconfirmed = true);
    });
  }

  /// Another patient was chosen: what was asked of the last one stays in
  /// the suggestions, but this screen starts afresh.
  void _stopAsking() {
    _askTimer?.cancel();
    _askTimer = null;
    _askedAt = null;
    _unconfirmed = false;
  }

  /// The SMS amount is what is to be collected now.
  bool _amountMatches(int paise) =>
      mounted && !_saving && _ready && (_total * 100).round() == paise;

  bool _matches(int paise) =>
      (_open != null || _qrOpen) && _amountMatches(paise);

  /// A credit for exactly the total, once per message. Within
  /// [unconfirmedAfter] of the QR or bank details going up it is recorded
  /// straight away; later, the doctor is asked first, as the amount alone
  /// can't say who paid it.
  Future<void> _onSms(BankSms sms, DateTime since) async {
    // Sent well before we were waiting: a late message for earlier money.
    final late = sms.sent.isBefore(since.subtract(const Duration(minutes: 1)));
    if (_confirming || late || !_matches(sms.paise)) return;
    _confirming = true;
    try {
      if (!await PaymentSms.claim(sms.key) || !_matches(sms.paise)) return;
      if (!mounted) return;
      // The bank way stays open; the QR is closed so the answer shows.
      final viaBank = _open == _Way.bank;
      if (_qrOpen) Navigator.of(context, rootNavigator: true).pop();
      final asked = _askedAt;
      final inTime =
          sms.trusted &&
          asked != null &&
          sms.sent.difference(asked) <= unconfirmedAfter &&
          !sms.sent.isBefore(asked.subtract(const Duration(minutes: 1)));
      final yes =
          inTime ||
          await showCruConfirm(
            context,
            title: '${DashFormat.rupees(_total)} received',
            message: [
              'Your bank SMS shows this amount.',
              if (sms.ref case final ref?) 'Ref $ref',
              'Is it from $_patientName?',
            ].join('\n'),
            cancelLabel: 'Not this one',
            confirmLabel: 'Confirm',
            barrierDismissible: false,
          );
      if (!yes || !_amountMatches(sms.paise)) return;
      try {
        await _collect(
          viaBank ? PaymentMode.bankTransfer : PaymentMode.upi,
          proof: ['Bank SMS', ?sms.ref].join(' '),
          bankRef: sms.ref ?? '',
        );
      } catch (_) {
        // Recording failed: let the same SMS be offered again.
        await PaymentSms.unclaim(sms.key);
        rethrow;
      }
    } finally {
      _confirming = false;
    }
  }

  /// Records what came in by [mode], then celebrates.
  Future<void> _collect(
    PaymentMode mode, {
    bool below = true,
    String? proof,
    // Set only when the bank's SMS confirmed the money ('' without a ref).
    String? bankRef,
  }) async {
    if (_saving || !_ready) return;
    FocusManager.instance.primaryFocus?.unfocus();
    // Exactly what was on screen, whatever the fields do later.
    final single = _single;
    final chosen = _chosen;
    final amounts = {for (final v in chosen) v.id: _value(_amounts[v.id]!)};
    final singleAmount = _value(_amount);
    final typed = _note.text.trim();
    final note = [if (typed.isNotEmpty) typed, ?proof].join(' · ');
    final patientId = _patientId!;
    final patientName = _patientName;
    setState(() {
      _saving = true;
      _error = null;
    });
    final visits = ref.read(visitRepositoryProvider);
    final revenue = ref.read(revenueRepositoryProvider);
    // What the receipt will itemise: the typed amount, or a line per
    // session. Taken from the same values being written, never re-derived.
    final receiptLines = <PaymentReceiptLine>[
      if (single)
        PaymentReceiptLine(
          description: typed.isEmpty ? 'Payment' : 'Payment \u00B7 $typed',
          amount: singleAmount,
        ),
      for (final v in chosen)
        PaymentReceiptLine(
          description:
              'Session \u00B7 '
              '${DateFormat('d MMM yyyy').format(v.scheduledStart)}',
          amount: amounts[v.id] ?? 0,
        ),
    ];
    _receiptRef = null;
    try {
      await recordCollection(
        visits: visits,
        revenue: revenue,
        onRecord: (id) => _receiptRef ??= id,
        patientId: patientId,
        patientName: patientName,
        single: single,
        singleAmount: singleAmount,
        sessions: amounts,
        mode: mode,
        note: note,
        onDone: (visitId, amount) {
          if (visitId == null) {
            _recorded = amount!;
            return;
          }
          _done.add(visitId);
          if (amount == null) return;
          _recorded += amount;
          _recordedCount++;
        },
      );
      await PaymentModeMemory.save(mode);
      _askTimer?.cancel();
      unawaited(
        ref.read(unconfirmedPaymentsProvider.notifier).settled(patientId),
      );
    } catch (e) {
      debugPrint('session collect failed: $e');
      if (mounted) {
        final all = _done.length + _chosen.length;
        setState(() => _saving = false);
        _fail(
          _done.isEmpty
              ? "Couldn't record the payment. Try again."
              : 'Recorded ${_done.length} of $all. Try the rest again.',
          below: below,
        );
      }
      return;
    }
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final count = _recordedCount;
    if (!single && count == 0) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('Already marked as paid.')));
    } else {
      final detail = single
          ? 'Collected from $patientName'
          : 'Collected from $patientName · '
                '$count ${count == 1 ? 'session' : 'sessions'}';
      // The bank-confirmed moment only when the bank's SMS said so.
      if (bankRef != null) {
        await showBankConfirmedTick(
          context,
          amount: DashFormat.rupees(_recorded),
          detail: detail,
          reference: bankRef.isEmpty ? null : bankRef,
        );
      } else {
        final receiptRef = _receiptRef;
        await showCollectedTick(
          context,
          amount: DashFormat.rupees(_recorded),
          detail: detail,
          // Nothing to number the receipt with means nothing to hand over,
          // so the tick behaves as it always did.
          onShare: receiptRef == null
              ? null
              : () => _shareReceipt(
                  reference: receiptRef,
                  patientId: patientId,
                  patientName: patientName,
                  amount: _recorded,
                  mode: mode,
                  lines: receiptLines,
                  note: typed,
                ),
        );
      }
    }
    if (!mounted || route == null) return;
    // This screen only, whatever may have opened above it.
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  /// Builds and shares the receipt for money just taken. The patient and
  /// clinic are read here, not before the tick, so the screen appears the
  /// moment the money is recorded and the lookups only happen if asked for.
  Future<String?> _shareReceipt({
    required String reference,
    required String patientId,
    required String patientName,
    required double amount,
    required PaymentMode mode,
    required List<PaymentReceiptLine> lines,
    required String note,
  }) async {
    final patient = await ref
        .read(patientRepositoryProvider)
        .getPatient(patientId);
    final clinic = ref.read(clinicDocSettingsProvider).value?.name;
    final receipt = PaymentReceipt(
      reference: reference,
      patientName: patientName,
      amount: amount,
      mode: mode,
      collectedAt: DateTime.now(),
      lines: lines,
      patient: patient,
      note: note.isEmpty ? null : note,
    );

    // Straight to the patient, on WhatsApp and by email, when we can. The
    // share sheet is the fallback, not the first offer: it makes the doctor
    // pick the patient out of their contacts for a receipt we already know
    // belongs to one.
    if (clinic != null && clinic.trim().isNotEmpty) {
      try {
        final result = await sendPaymentReceiptToPatient(
          receipt,
          clinicName: clinic.trim(),
        );
        if (result.sent) {
          final first = patientName.split(' ').first;
          return 'Sent to $first on ${result.channels}';
        }
      } catch (e) {
        debugPrint('receipt send failed, falling back to share: $e');
      }
    }

    await sharePaymentReceipt(receipt, clinic: clinic);
    return null;
  }

  void _toggle(_Way way) {
    setState(() {
      _open = _open == way ? null : way;
      _error = null;
    });
    if (_open != null) _startAsking();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final settings = ref.watch(clinicDocSettingsProvider).value;
    final upiIds = settings?.upiIds ?? const <String>[];
    final bank = settings == null
        ? const <(String, String)>[]
        : bankTransferRows(
            accountName: settings.bankAccountName,
            accountNumber: settings.bankAccountNumber,
            ifsc: settings.bankIfsc,
            bankName: settings.bankName,
          );
    final phoneApps =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    // Every way that opens here receives into the clinic's account.
    final awaitingSms =
        _smsOn && (_open != null || _qrOpen) && _ready && !_loading && !_saving;
    _listenForSms(awaitingSms);
    final unconfirmed = _unconfirmed && _askedAt != null && !_saving;
    final wait = unconfirmed
        ? _Wait.unconfirmed
        : awaitingSms
        ? _Wait.waiting
        : _Wait.none;
    // The QR card listens; it can't be told during this build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _wait.value = wait;
    });

    final cashLabel = _saving ? 'Saving…' : 'Cash';
    final ways = <Widget>[
      // Cash is a way like the others, recorded at a tap.
      _WayRow(
        leading: _cashTile(),
        title: 'Mark collected',
        detail: cashLabel,
        open: false,
        onTap: _saving
            ? null
            : _ready
            ? () => _collect(PaymentMode.cash)
            : () => _fail('Enter what to collect first.'),
        child: null,
      ),
      // Each saved UPI ID (up to 3) shows its own QR, as a UPI app does.
      for (var i = 0; i < upiIds.length; i++)
        _WayRow(
          leading: PayBrandIcon(
            payBrandForUpiId(upiIds[i]) ?? PayBrand.upi,
            size: _tile,
          ),
          title: upiIds.length == 1 ? 'UPI ID' : 'UPI ID ${i + 1}',
          detail: upiIds[i],
          open: false,
          onTap: () => _showUpiQr(settings!, i),
          child: null,
        ),
      if (settings != null && upiIds.length < 3)
        _WayRow(
          leading: PayBrandIcon(PayBrand.upi, size: _tile),
          title: upiIds.isEmpty ? 'UPI ID' : 'Add another UPI ID',
          open: false,
          onTap: () => _editUpi(settings, upiIds.length),
          child: null,
        ),
      if (bank.isNotEmpty)
        _WayRow(
          leading: BankMark(bankName: settings!.bankName, size: _tile),
          title: 'Bank account',
          detail: settings.bankName.trim().isEmpty
              ? null
              : settings.bankName.trim(),
          open: _open == _Way.bank,
          onTap: () => _toggle(_Way.bank),
          child: _bankDetails(c, settings, bank),
        ),
      if (phoneApps)
        _WayRow(
          leading: const PayAppsCluster(size: _tile),
          title: 'Other payment apps',
          open: _open == _Way.apps,
          onTap: () => _toggle(_Way.apps),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final (brand, scheme) in _apps)
                    _AppButton(
                      brand: brand,
                      onTap: () => _openApp(brand.label, scheme),
                    ),
                ],
              ),
              const SizedBox(height: CruSpace.s12),
              _received(PaymentMode.upi),
            ],
          ),
        ),
    ];

    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    // No backing out while the money is being written. A sheet like the
    // others: a title, a form that scrolls, and the buttons in the column
    // below it, so they never cover a field.
    return PopScope(
      canPop: !_saving,
      // heightFactor 1: the sheet is only as tall as the form, not the screen.
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CruSize.remindersDialog),
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s24,
                    CruSpace.s12,
                    CruSpace.s24,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: CruSpace.s20),
                          decoration: ShapeDecoration(
                            color: c.track,
                            shape: cruShape(CruRadius.full),
                          ),
                        ),
                      ),
                      Text(
                        'Collect payment',
                        style: CruType.title2.tint(c.label),
                      ),
                      if (widget.visits.isNotEmpty) ...[
                        const SizedBox(height: CruSpace.s2),
                        Text(
                          _patientName,
                          style: CruType.subhead.w500.tint(c.label2),
                        ),
                      ],
                      const SizedBox(height: CruSpace.s16),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CruSpace.s24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.visits.isEmpty) ...[
                          CruPickerField(
                            label: 'Patient',
                            icon: CruIcons.search,
                            value: _patientId == null ? null : _patientName,
                            placeholder: 'Search by name or phone',
                            onTap: _choosePatient,
                          ),
                          const SizedBox(height: CruSpace.s16),
                        ],
                        AnimatedSize(
                          duration: _motion,
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _sessions.isEmpty && !_single
                              ? const SizedBox(width: double.infinity)
                              : TweenAnimationBuilder<double>(
                                  key: ValueKey(_patientId),
                                  // Already there when they came picked.
                                  tween: Tween(
                                    begin: widget.visits.isEmpty ? 0 : 1,
                                    end: 1,
                                  ),
                                  duration: _motion,
                                  curve: Curves.easeOutCubic,
                                  builder: (context, t, child) => Opacity(
                                    opacity: t,
                                    child: Transform.translate(
                                      offset: Offset(0, (1 - t) * CruSpace.s16),
                                      child: child,
                                    ),
                                  ),
                                  child: _owed(c),
                                ),
                        ),
                        if (_patientId != null && !_loaded) ...[
                          if (_loading)
                            Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.accent,
                              ),
                            )
                          else ...[
                            Text(
                              "Couldn't load sessions.",
                              style: CruType.subhead.tint(c.redText),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: CruLink(
                                label: 'Try again',
                                onPressed: () => _reload(),
                              ),
                            ),
                          ],
                          const SizedBox(height: CruSpace.s16),
                        ],
                        CruTextField(
                          label: 'Note',
                          optional: true,
                          controller: _note,
                          enabled: !_saving,
                          textCapitalization: TextCapitalization.sentences,
                        ),
                        const SizedBox(height: CruSpace.s20),
                        Text(
                          'Receive the payment by',
                          style: CruType.headline.tint(c.label),
                        ),
                        const SizedBox(height: CruSpace.s8),
                        if (wait != _Wait.none) ...[
                          Text(
                            wait.message,
                            style: CruType.subhead.tint(c.amberText),
                          ),
                          const SizedBox(height: CruSpace.s8),
                        ],
                        CruCard(
                          padding: const EdgeInsets.symmetric(
                            vertical: CruSpace.s4,
                          ),
                          child: Column(
                            children: [
                              for (var i = 0; i < ways.length; i++) ...[
                                if (i > 0) const _Dashes(),
                                ways[i],
                              ],
                            ],
                          ),
                        ),
                        if (_error case final error? when _errorBelow) ...[
                          const SizedBox(height: CruSpace.s12),
                          Text(error, style: CruType.subhead.tint(c.redText)),
                        ],
                        const SizedBox(height: CruSpace.s16),
                      ],
                    ),
                  ),
                ),
                if (_error case final error? when !_errorBelow)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s24,
                      CruSpace.s8,
                      CruSpace.s24,
                      0,
                    ),
                    child: Text(error, style: CruType.subhead.tint(c.redText)),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    CruSpace.s24,
                    CruSpace.s12,
                    CruSpace.s24,
                    keyboard > 0 ? CruSpace.s12 : CruSpace.s24,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: CruButton(
                          label: 'Cancel',
                          kind: CruButtonKind.secondary,
                          expand: true,
                          large: true,
                          onPressed: _saving
                              ? null
                              : () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Cash's tile, in the size of the brand marks beside it.
  Widget _cashTile() => const ToneTile(icon: CruIcons.rupee, size: _tile);

  static final _money = <TextInputFormatter>[
    // A pasted "1,500" would otherwise be cut to 1.
    FilteringTextInputFormatter.deny(','),
    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
  ];

  /// What the patient owes for: their sessions, or one amount.
  Widget _owed(CruColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_sessions.isNotEmpty) ...[
        _sessionsCard(c),
        const SizedBox(height: CruSpace.s16),
      ] else if (_single) ...[
        Text('No unpaid sessions', style: CruType.subhead.tint(c.label2)),
        const SizedBox(height: CruSpace.s12),
        CruTextField(
          label: 'Amount',
          controller: _amount,
          prefix: '₹',
          hint: '0',
          tabular: true,
          enabled: !_saving,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: _money,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: CruSpace.s16),
      ],
    ],
  );

  Widget _sessionsCard(CruColors c) => CruCard(
    padding: const EdgeInsets.all(CruSpace.s16),
    child: Column(
      children: [
        _sessionList(c),
        const SizedBox(height: CruSpace.s8),
        const CruSeparator(),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: Text('Total', style: CruType.callout.w600.tint(c.label)),
            ),
            Text(
              DashFormat.rupees(_total),
              style: CruType.amount.tabular.tint(c.label),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _sessionList(CruColors c) {
    final rows = [
      for (final v in _sessions)
        if (!_done.contains(v.id)) v,
    ];
    final height = MediaQuery.textScalerOf(context).scale(_rowHeight);
    final scrolls = rows.length > _rowsShown;
    return SizedBox(
      height: height * (scrolls ? _rowsShown : rows.length),
      child: Scrollbar(
        controller: _rowsScroll,
        thumbVisibility: scrolls,
        child: ListView.builder(
          controller: _rowsScroll,
          padding: EdgeInsets.only(right: scrolls ? CruSpace.s12 : 0),
          // A short list leaves the drag to the page.
          physics: scrolls
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          itemExtent: height,
          itemCount: rows.length,
          itemBuilder: (context, i) => _sessionRow(c, rows[i]),
        ),
      ),
    );
  }

  void _tick(String id, bool on) => setState(() {
    on ? _ticked.add(id) : _ticked.remove(id);
    _error = null;
  });

  Widget _sessionRow(CruColors c, Visit v) {
    final ticked = _ticked.contains(v.id);
    final t = v.scheduledStart;
    final date = DateFormat('EEE, d MMM · h:mm a').format(t);
    return Row(
      children: [
        Checkbox(
          value: ticked,
          activeColor: c.accent,
          semanticLabel: 'Collect for $date',
          onChanged: _saving ? null : (on) => _tick(v.id, on == true),
        ),
        const SizedBox(width: CruSpace.s8),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _saving ? null : () => _tick(v.id, !ticked),
            // As in the patient's visit list: date tile, title, day · time.
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
              child: Row(
                children: [
                  CruDateTile(
                    month: PatientFormat.month(t),
                    day: PatientFormat.dayOfMonth(t),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          visitTitle(v),
                          style: CruType.callout.tint(c.label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        CruTimeText(
                          '${PatientFormat.weekdayShort(t)} · '
                          '${DashFormat.time(t)}',
                          style: CruType.subhead.tabular.tint(c.label2),
                          timeColor: c.accentText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (ticked) ...[
          const SizedBox(width: CruSpace.s12),
          SizedBox(
            width: CruSpace.s32 * 3,
            child: TextField(
              controller: _amounts[v.id],
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: _money,
              textAlign: TextAlign.end,
              style: CruType.callout.tabular.tint(c.label),
              // The ₹ stays shown, focused or not.
              decoration: InputDecoration(
                prefixIcon: Padding(
                  padding: const EdgeInsets.only(left: CruSpace.s12),
                  child: Text(
                    '₹',
                    style: CruType.callout.tabular.tint(c.label2),
                  ),
                ),
                prefixIconConstraints: const BoxConstraints(),
                hintText: '0',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ],
    );
  }

  Widget _received(PaymentMode mode) => CruButton(
    label: 'Received, mark collected',
    kind: CruButtonKind.inset,
    expand: true,
    onPressed: _saving || !_ready ? null : () => _collect(mode),
  );

  Widget _bankDetails(
    CruColors c,
    ClinicDocSettings s,
    List<(String, String)> rows,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_ready) ...[
        Center(
          child: PaymentQr(
            data: buildUpiUri(
              upiId: accountUpiAddress(s.bankAccountNumber, s.bankIfsc),
              payeeName: s.bankPayeeName,
              amount: _total,
              note: _single ? 'Payment' : 'Sessions',
            ),
            size: 220,
            label: 'Bank account payment QR code',
          ),
        ),
        const SizedBox(height: CruSpace.s8),
        Text(
          'Not every UPI app can pay this QR. The details below always work.',
          textAlign: TextAlign.center,
          style: CruType.subhead.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s12),
      ],
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: CruType.caption.tint(c.label2)),
                    Text(value, style: CruType.callout.tabular.tint(c.label)),
                  ],
                ),
              ),
              CruCapsuleButton(
                label: 'Copy',
                semanticLabel: 'Copy $label',
                onPressed: () => Clipboard.setData(ClipboardData(text: value)),
              ),
            ],
          ),
        ),
      const SizedBox(height: CruSpace.s8),
      _received(PaymentMode.bankTransfer),
    ],
  );
}

/// One way of receiving: its row, and what opens under it.
class _WayRow extends StatelessWidget {
  const _WayRow({
    required this.leading,
    required this.title,
    this.detail,
    required this.open,
    required this.onTap,
    required this.child,
  });

  final Widget leading;
  final String title;
  final String? detail;
  final bool open;
  final VoidCallback? onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(CruSpace.s16),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: CruSpace.s16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: CruType.text.w600.tint(c.label)),
                        if (detail != null)
                          Text(
                            detail!,
                            style: CruType.caption.tint(c.label2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  CruIcon(
                    open ? CruIcons.chevronDown : CruIcons.chevronRight,
                    size: 18,
                    color: c.label3,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open && child != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              0,
              CruSpace.s16,
              CruSpace.s16,
            ),
            child: child,
          ),
      ],
    );
  }
}

/// One payment app: its mark, its name, and a tap that opens it.
class _AppButton extends StatelessWidget {
  const _AppButton({required this.brand, required this.onTap});

  final PayBrand brand;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      button: true,
      label: 'Open ${brand.label}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(CruSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PayBrandIcon(brand, size: 48),
              const SizedBox(height: CruSpace.s6),
              Text(brand.label, style: CruType.caption.w500.tint(c.label2)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, 1),
    painter: _DashPainter(context.cru.separator),
  );
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 10) {
      canvas.drawLine(Offset(x, 0.5), Offset(x + 6, 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

class _UpiDialog extends StatefulWidget {
  const _UpiDialog({required this.initial});

  final String initial;

  @override
  State<_UpiDialog> createState() => _UpiDialogState();
}

class _UpiDialogState extends State<_UpiDialog> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  String get _value => _field.text.trim();

  bool get _ok => _value.isNotEmpty && validateUpiId(_value) == null;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Your UPI ID'),
      content: TextField(
        controller: _field,
        autofocus: true,
        keyboardType: TextInputType.emailAddress,
        decoration: InputDecoration(
          hintText: 'name@bank',
          errorText: validateUpiId(_value),
        ),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _ok ? () => Navigator.pop(context, _value) : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

enum _UpiQrChoice { received, change, remove }

/// The clinic's UPI QR as a card, like a payment app's "Scan to pay": the
/// payee, a large QR with the UPI mark in the middle, the amount, and the
/// UPI ID small with a copy button. With several IDs, chips switch between
/// them. Pops (choice, index of the ID shown).
class _UpiQrCard extends StatefulWidget {
  const _UpiQrCard({
    required this.payee,
    required this.upiIds,
    required this.initial,
    required this.uriFor,
    required this.canReceive,
    required this.wait,
    required this.patientName,
    this.patientId,
    this.askedAt,
    this.amount,
  });

  /// Who is paying, shown at the top with their photo or monogram.
  final String patientName;
  final String? patientId;

  /// When the 5 minutes for the bank SMS began; null when not counting.
  final DateTime? askedAt;

  /// Every ticked session has its amount, so it can be recorded.
  final bool canReceive;

  /// Whether the bank's SMS is awaited, or has not come in time.
  final ValueListenable<_Wait> wait;
  final String payee;
  final List<String> upiIds;
  final int initial;
  final String Function(String upiId) uriFor;
  final double? amount;

  @override
  State<_UpiQrCard> createState() => _UpiQrCardState();
}

class _UpiQrCardState extends State<_UpiQrCard> {
  late int _index = widget.initial.clamp(0, widget.upiIds.length - 1);

  void _onTick() {
    if (_left == Duration.zero) {
      SecondClock.instance.removeListener(_onTick);
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    if (widget.askedAt != null && _left > Duration.zero) {
      SecondClock.instance.addListener(_onTick);
    }
  }

  @override
  void dispose() {
    SecondClock.instance.removeListener(_onTick);
    super.dispose();
  }

  /// What is left of the 5 minutes for the bank SMS.
  Duration get _left {
    final asked = widget.askedAt;
    if (asked == null) return Duration.zero;
    final left = unconfirmedAfter - DateTime.now().difference(asked);
    return left.isNegative ? Duration.zero : left;
  }

  static String _clock(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  void _pop(_UpiQrChoice choice) => Navigator.of(context).pop((choice, _index));

  /// The QR as drawn, for sharing as a picture.
  final _shot = GlobalKey();
  bool _sharing = false;

  /// Sends the QR picture with the amount and UPI ID as text, so it can go
  /// to the patient on WhatsApp (or anywhere) as a payment reminder.
  Future<void> _share(String id) async {
    final box = _shot.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || _sharing) return;
    setState(() => _sharing = true);
    try {
      final image = await box.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return;
      final amount = widget.amount;
      final to = widget.payee.isEmpty ? '' : ' to ${widget.payee}';
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              png.buffer.asUint8List(),
              mimeType: 'image/png',
              name: 'upi_qr.png',
            ),
          ],
          text: [
            amount == null
                ? 'Payment$to'
                : 'Please pay ${DashFormat.rupees(amount)}$to.',
            'Scan the QR in any UPI app, or pay to UPI ID: $id',
          ].join('\n'),
        ),
      );
    } catch (e) {
      debugPrint('QR share failed: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final id = widget.upiIds[_index];
    final brand = payBrandForUpiId(id) ?? PayBrand.upi;
    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s24,
      ),
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(CruRadius.card),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(CruSpace.s20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                MobileAvatar(
                  name: widget.patientName,
                  patientId: widget.patientId,
                  size: 36,
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.payee.isEmpty ? 'Scan to pay' : widget.payee,
                        style: CruType.headline.tint(c.label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Payment for · ${widget.patientName}',
                        style: CruType.subhead.tint(c.label2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: CruIcon(CruIcons.close, size: 18, color: c.label2),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            if (widget.upiIds.length > 1) ...[
              const SizedBox(height: CruSpace.s12),
              Wrap(
                spacing: CruSpace.s8,
                runSpacing: CruSpace.s8,
                children: [
                  for (var i = 0; i < widget.upiIds.length; i++)
                    CruCapsuleButton(
                      label: 'UPI ${i + 1}',
                      kind: i == _index
                          ? CruCapsuleKind.tinted
                          : CruCapsuleKind.inset,
                      onPressed: () => setState(() => _index = i),
                    ),
                ],
              ),
            ],
            const SizedBox(height: CruSpace.s16),
            // As wide as the card allows: the QR is what this is for.
            LayoutBuilder(
              builder: (context, box) {
                final side = box.maxWidth - CruSpace.s20 * 2 - 2;
                return RepaintBoundary(
                  key: _shot,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: CruColors.day.surface,
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(CruRadius.control),
                        side: BorderSide(color: c.hairline),
                      ),
                    ),
                    child: Center(
                      child: PaymentQr(
                        key: ValueKey(id),
                        data: widget.uriFor(id),
                        size: side,
                        label: 'UPI payment QR code for $id',
                        center: Container(
                          padding: const EdgeInsets.all(CruSpace.s8),
                          decoration: ShapeDecoration(
                            color: CruColors.day.surface,
                            shape: const CircleBorder(),
                            shadows: const [
                              BoxShadow(
                                blurRadius: 8,
                                color: Color(0x22000000),
                              ),
                            ],
                          ),
                          child: PayBrandIcon(brand, size: side * 0.12),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (widget.amount case final a?) ...[
              const SizedBox(height: CruSpace.s16),
              Text(
                DashFormat.rupees(a),
                textAlign: TextAlign.center,
                style: CruType.title.tabular.tint(c.label),
              ),
            ],
            const SizedBox(height: CruSpace.s4),
            // The UPI ID on the left; the bank SMS countdown on the right.
            Row(
              children: [
                Flexible(
                  child: Text(
                    id,
                    style: CruType.caption.tint(c.label2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Copy UPI ID',
                  visualDensity: VisualDensity.compact,
                  icon: CruIcon(CruIcons.copy, size: 14, color: c.label3),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: id));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(content: Text('UPI ID copied')),
                    );
                  },
                ),
                if (widget.askedAt != null) ...[
                  const Spacer(),
                  Text(
                    _clock(_left),
                    semanticsLabel: 'Time left for the bank SMS',
                    style: CruType.title.tabular
                        .copyWith(fontWeight: FontWeight.w700, height: 1)
                        .tint(_left == Duration.zero ? c.amberText : c.label),
                  ),
                ],
              ],
            ),
            ValueListenableBuilder(
              valueListenable: widget.wait,
              builder: (context, wait, _) => AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: wait == _Wait.none
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: CruSpace.s4),
                        child: Text(
                          wait.message,
                          textAlign: TextAlign.center,
                          style: CruType.subhead.tint(c.amberText),
                        ),
                      ),
              ),
            ),
            if (widget.canReceive) ...[
              const SizedBox(height: CruSpace.s12),
              CruButton(
                label: 'Received, mark collected',
                icon: CruIcons.check,
                expand: true,
                large: true,
                onPressed: () => _pop(_UpiQrChoice.received),
              ),
            ],
            const SizedBox(height: CruSpace.s8),
            CruButton(
              label: _sharing ? 'Preparing…' : 'Share QR',
              icon: CruIcons.whatsapp,
              kind: widget.canReceive
                  ? CruButtonKind.secondary
                  : CruButtonKind.primary,
              expand: true,
              large: true,
              onPressed: _sharing ? null : () => _share(id),
            ),
            const SizedBox(height: CruSpace.s4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: CruSpace.s24,
              children: [
                CruLink(
                  label: 'Change',
                  onPressed: () => _pop(_UpiQrChoice.change),
                ),
                CruLink(
                  label: 'Remove',
                  onPressed: () => _pop(_UpiQrChoice.remove),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
