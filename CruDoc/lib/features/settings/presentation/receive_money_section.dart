import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/revenue/data/payment_sms.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/settings/presentation/documents/documents_kit.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Receive money: the clinic's UPI ID and bank account, their QR
/// codes, and (Android) confirming payments from the bank's SMS.
class ReceiveMoneySection extends ConsumerStatefulWidget {
  const ReceiveMoneySection({super.key});

  @override
  ConsumerState<ReceiveMoneySection> createState() =>
      _ReceiveMoneySectionState();
}

class _ReceiveMoneySectionState extends ConsumerState<ReceiveMoneySection> {
  /// The fields of [ClinicDocSettings] edited here, and only these are saved.
  static const _keys = [
    'upiId',
    'upiName',
    'bankAccountName',
    'bankAccountNumber',
    'bankIfsc',
    'bankName',
  ];

  final _fields = {for (final k in _keys) k: TextEditingController()};

  /// Null until the settings have loaded: nothing is saved before that.
  ClinicDocSettings? _settings;
  final _saved = {for (final k in _keys) k: ''};

  bool _saving = false;
  String? _error;
  bool _smsOn = false;
  bool _smsRefused = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      clinicDocSettingsProvider,
      (_, next) => _take(next),
      fireImmediately: true,
    );
    PaymentSms.isOn().then((on) {
      if (mounted) setState(() => _smsOn = on);
    });
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Shows what is stored, without overwriting anything being typed.
  void _take(AsyncValue<ClinicDocSettings> next) {
    final s = next.value;
    if (s == null || next.isLoading) return;
    final map = s.toMap();
    for (final k in _keys) {
      final value = (map[k] as String).trim();
      if (_fields[k]!.text.trim() == _saved[k]) _fields[k]!.text = value;
      _saved[k] = value;
    }
    setState(() => _settings = s);
  }

  Map<String, String> get _changed => {
    for (final k in _keys)
      if (_fields[k]!.text.trim() != _saved[k]) k: _fields[k]!.text.trim(),
  };

  bool _valid(Map<String, String> changed) =>
      validateUpiId(changed['upiId']) == null &&
      validateAccountNumber(changed['bankAccountNumber']) == null &&
      validateIfsc(changed['bankIfsc']) == null;

  Future<void> _save() async {
    final changed = _changed;
    if (_settings == null || _saving || changed.isEmpty || !_valid(changed)) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await DocRepository.instance.savePaymentFields(changed);
    } catch (e) {
      debugPrint('payment details save failed: $e');
      _error = "Couldn't save. Try again.";
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _setSms(bool on) async {
    final now = await PaymentSms.setOn(on);
    if (!mounted) return;
    setState(() {
      _smsOn = now;
      _smsRefused = on && !now;
    });
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    FormFieldValidator<String>? validator,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.none,
    List<TextInputFormatter>? formatters,
  }) => CruTextField(
    label: label,
    controller: _fields[key]!,
    optional: true,
    enabled: _settings != null && !_saving,
    hint: hint,
    validator: validator,
    keyboardType: keyboardType,
    textCapitalization: capitalization,
    inputFormatters: formatters,
    onChanged: (_) => setState(() {}),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final changed = _changed;
    final upi = _saved['upiId']!;
    final account = _saved['bankAccountNumber']!;
    final ifsc = _saved['bankIfsc']!;
    final s = _settings;
    final hasBank = account.isNotEmpty && ifsc.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          icon: CruIcons.bank,
          tone: TileTone.treat,
          title: 'Where patients pay',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DocFieldPair(
                first: _field(
                  'upiId',
                  'UPI ID',
                  hint: 'name@bank',
                  validator: validateUpiId,
                  keyboardType: TextInputType.emailAddress,
                ),
                second: _field(
                  'upiName',
                  'Name shown when paying',
                  capitalization: TextCapitalization.words,
                ),
              ),
              const SizedBox(height: CruSpace.s16),
              DocFieldPair(
                first: _field(
                  'bankAccountName',
                  'Account holder name',
                  capitalization: TextCapitalization.words,
                ),
                second: _field(
                  'bankAccountNumber',
                  'Account number',
                  validator: validateAccountNumber,
                  keyboardType: TextInputType.number,
                  formatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(20),
                  ],
                ),
              ),
              const SizedBox(height: CruSpace.s16),
              DocFieldPair(
                first: _field(
                  'bankIfsc',
                  'IFSC',
                  validator: validateIfsc,
                  capitalization: TextCapitalization.characters,
                  formatters: [
                    FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                    LengthLimitingTextInputFormatter(11),
                    TextInputFormatter.withFunction(
                      (_, v) => v.copyWith(text: v.text.toUpperCase()),
                    ),
                  ],
                ),
                second: _field(
                  'bankName',
                  'Bank name',
                  capitalization: TextCapitalization.words,
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: CruSpace.s12),
                Text(error, style: CruType.subhead.tint(c.amberText)),
              ],
              const SizedBox(height: CruSpace.s16),
              Align(
                alignment: Alignment.centerLeft,
                child: CruButton(
                  label: _saving ? 'Saving…' : 'Save',
                  onPressed:
                      s == null ||
                          _saving ||
                          changed.isEmpty ||
                          !_valid(changed)
                      ? null
                      : _save,
                ),
              ),
            ],
          ),
        ),
        if (s != null && (upi.isNotEmpty || hasBank)) ...[
          const SizedBox(height: CruSpace.cardGap),
          SettingsCard(
            icon: const CruIconData.glyph(PhosphorIconsRegular.qrCode),
            tone: TileTone.opinion,
            title: 'Your QR codes',
            child: Wrap(
              alignment: WrapAlignment.spaceEvenly,
              spacing: CruSpace.s24,
              runSpacing: CruSpace.s24,
              children: [
                if (upi.isNotEmpty)
                  _qr(
                    'UPI ID',
                    upi,
                    s.upiName.trim().isNotEmpty ? s.upiName : s.name,
                  ),
                if (hasBank)
                  _qr(
                    'Bank account',
                    accountUpiAddress(account, ifsc),
                    s.bankPayeeName,
                    line:
                        'Not every UPI app pays this kind of QR. Test it with ₹1.',
                  ),
              ],
            ),
          ),
        ],
        if (PaymentSms.supported) ...[
          const SizedBox(height: CruSpace.cardGap),
          SettingsGroup(
            children: [
              SettingsRow(
                icon: const CruIconData.glyph(PhosphorIconsRegular.chatText),
                title: 'Confirm from bank SMS',
                detail: 'Messages are read on this phone only, never uploaded.',
                on: _smsOn,
                onTap: () => _setSms(!_smsOn),
              ),
              if (_smsRefused)
                Padding(
                  padding: const EdgeInsets.all(CruSpace.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Android blocked SMS for CruDoc. In App info, tap ⋮ › '
                        'Allow restricted settings, then Permissions › SMS › '
                        'Allow. Come back and turn this on again.',
                        style: CruType.subhead.tint(c.amberText),
                      ),
                      const SizedBox(height: CruSpace.s8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CruButton(
                          label: 'Open App info',
                          kind: CruButtonKind.inset,
                          onPressed: PaymentSms.openAppInfo,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _qr(String title, String address, String payee, {String? line}) {
    final c = context.cru;
    return SizedBox(
      width: 260,
      child: Column(
        children: [
          Text(title, style: CruType.headline.tint(c.label)),
          const SizedBox(height: CruSpace.s12),
          PaymentQr(
            data: buildUpiUri(
              upiId: address,
              payeeName: payee,
              note: 'Payment',
            ),
            size: 220,
            label: '$title payment QR code',
          ),
          if (line != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              line,
              textAlign: TextAlign.center,
              style: CruType.subhead.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }
}
