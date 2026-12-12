import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/patient_export.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/presentation/powered_by_sarvam.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_suggestion_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "Just extract text": the picture small on top and the text Sarvam read
/// from it, editable. The text can be copied or saved as a .txt file, the
/// picture saved as a JPEG, or the text carried on to a patient. Nothing is
/// written to the patient's files here.
///
/// [text] is the photo's own note box, so what is edited here is what the
/// photo's note holds when the person goes back to Review photos or on to a
/// patient.
class ScanExtractPage extends StatefulWidget {
  const ScanExtractPage({
    super.key,
    required this.page,
    required this.text,
    required this.onUseForPatient,
  });

  final ScannedPage page;
  final TextEditingController text;

  /// Called once this page has closed, to open the "Use for" choices.
  final VoidCallback onUseForPatient;

  @override
  State<ScanExtractPage> createState() => _ScanExtractPageState();
}

class _ScanExtractPageState extends State<ScanExtractPage> {
  /// The text as it was when it was last copied or saved as text.
  String? _kept;

  bool get _unsaved =>
      widget.text.text.trim().isNotEmpty && widget.text.text != _kept;

  String get _stamp => DateFormat('yyyy-MM-dd-HHmm').format(DateTime.now());

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text.text));
    _kept = widget.text.text;
    if (mounted) mobileSay(context, 'Copied');
  }

  Future<void> _saveText() async {
    final text = widget.text.text;
    if (text.trim().isEmpty) return;
    try {
      final done = await deliverFile(
        'scan-$_stamp.txt',
        Uint8List.fromList(utf8.encode(text)),
      );
      if (!done) return;
      _kept = text;
      if (mounted) mobileSay(context, 'Saved');
    } catch (e) {
      debugPrint('[ScanExtract] text not saved: $e');
      if (mounted) mobileSay(context, "Couldn't save the text. Try again.");
    }
  }

  Future<void> _savePicture() async {
    try {
      final done = await deliverFile('scan-$_stamp.jpg', widget.page.jpeg);
      if (done && mounted) mobileSay(context, 'Saved');
    } catch (e) {
      debugPrint('[ScanExtract] picture not saved: $e');
      if (mounted) mobileSay(context, "Couldn't save the picture. Try again.");
    }
  }

  Future<void> _leave() async {
    if (_unsaved) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Your work will be lost. Leave?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _use() {
    FocusScope.of(context).unfocus();
    final next = widget.onUseForPatient;
    Navigator.of(context).pop();
    next();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: ScanScaffold(
        title: 'Extracted text',
        bottom: MobilePrimaryButton(
          label: 'Use for a patient',
          onPressed: _use,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MobileMetrics.gutter,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ScanStack(pages: [widget.page]),
            ),
          ),
          const SizedBox(height: CruSpace.s12),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MobileMetrics.gutter,
            ),
            child: ListenableBuilder(
              listenable: widget.text,
              builder: (context, _) {
                final limit = scanNoteLimit(widget.text.text, sarvam: true);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MobileField(
                      child: TextField(
                        controller: widget.text,
                        minLines: 8,
                        maxLines: null,
                        maxLength: limit,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        style: MobileType.input.tint(c.label),
                        decoration: const InputDecoration.collapsed(
                          hintText: '',
                        ).copyWith(counterText: ''),
                      ),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    Row(
                      children: [
                        const Flexible(
                          child: PoweredBySarvam(label: 'Read by Sarvam AI'),
                        ),
                        const Spacer(),
                        Text(
                          '${widget.text.text.characters.length} / $limit',
                          style: MobileType.caption
                              .tint(c.label3)
                              .copyWith(fontFeatures: CruType.tabular),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: CruSpace.s16),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MobileMetrics.gutter,
            ),
            child: Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                _Capsule(label: 'Copy', onTap: _copy),
                _Capsule(
                  label: 'Save as text',
                  icon: CruIcons.download,
                  onTap: _saveText,
                ),
                _Capsule(
                  label: 'Save picture',
                  icon: CruIcons.download,
                  onTap: _savePicture,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A secondary action: an inset-filled capsule.
class _Capsule extends StatelessWidget {
  const _Capsule({required this.label, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;
  final CruIconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, _) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
        decoration: ShapeDecoration(
          color: c.inset,
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              CruIcon(icon!, size: 16, color: c.label),
              const SizedBox(width: CruSpace.s8),
            ],
            Text(
              label,
              style: MobileType.subhead
                  .tint(c.label)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
