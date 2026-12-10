import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/patients/data/note_headings.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Note headings: the user's own headings for the patient note,
/// beside the ones that come with their speciality.
class NoteHeadingsSection extends ConsumerStatefulWidget {
  const NoteHeadingsSection({super.key});

  @override
  ConsumerState<NoteHeadingsSection> createState() =>
      _NoteHeadingsSectionState();
}

class _NoteHeadingsSectionState extends ConsumerState<NoteHeadingsSection> {
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(List<String> headings) async {
    try {
      await saveCustomNoteHeadings(ref, headings);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showIsland(
        const SnackBar(content: Text("Couldn't save the heading. Try again.")),
      );
    }
  }

  void _add() {
    // The note adds the colon itself.
    final name = _name.text.trim().replaceFirst(RegExp(r':+$'), '').trim();
    if (name.isEmpty) return;
    final taken = ref
        .read(noteHeadingsProvider)
        .any((h) => h.toLowerCase() == name.toLowerCase());
    if (taken) {
      setState(() => _error = 'You already have this heading');
      return;
    }
    _name.clear();
    setState(() => _error = null);
    // Not awaited: offline, the write finishes later.
    _save([...ref.read(customNoteHeadingsProvider), name]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final custom = ref.watch(customNoteHeadingsProvider);
    final builtIn = specialtyNoteHeadings(
      ref.watch(activeDoctorSpecialtyProvider).value?.type,
    );

    Widget row(String name, {Widget? action}) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: CruSize.control),
      child: Row(
        children: [
          Expanded(child: Text(name, style: CruType.text.tint(c.label))),
          ?action,
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CruCard(
          semanticLabel: 'Your headings',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Your headings', style: CruType.headline.tint(c.label)),
              const SizedBox(height: CruSpace.s12),
              for (final h in custom)
                row(
                  h,
                  action: CruLink(
                    label: 'Remove',
                    onPressed: () => _save([
                      for (final other in custom)
                        if (other != h) other,
                    ]),
                  ),
                ),
              if (custom.isNotEmpty) const SizedBox(height: CruSpace.s12),
              CruTextField(
                label: 'New heading',
                controller: _name,
                hint: 'Diet advice',
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: CruSpace.s8),
                Text(_error!, style: CruType.caption.w500.tint(c.amberText)),
              ],
              const SizedBox(height: CruSpace.s12),
              Align(
                alignment: Alignment.centerLeft,
                child: CruButton(label: 'Add heading', onPressed: _add),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.cardGap),
        CruCard(
          semanticLabel: 'Included headings',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Included with your speciality',
                style: CruType.headline.tint(c.label),
              ),
              const SizedBox(height: CruSpace.s12),
              for (final h in builtIn) row(h),
            ],
          ),
        ),
      ],
    );
  }
}
