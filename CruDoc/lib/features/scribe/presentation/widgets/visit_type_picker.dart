import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/scribe/data/visit_template_store.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The type of visit being recorded; null is the usual note.
class VisitTypePicker extends ConsumerWidget {
  const VisitTypePicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final VisitTemplate? selected;
  final ValueChanged<VisitTemplate?> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final templates = ref.watch(visitTemplatesProvider);
    // A picked type that is then changed or deleted takes effect too.
    ref.listen(visitTemplatesProvider, (_, next) {
      final s = selected;
      if (s == null || !ref.read(clinicVisitTemplatesProvider).hasValue) return;
      final now = next.where((t) => t.id == s.id).firstOrNull;
      if (!identical(now, s)) onSelected(now);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Type of visit',
                style: CruType.groupLabel.tint(c.label3),
              ),
            ),
            if (ref.watch(canEditVisitTemplatesProvider))
              CruLink(
                label: 'Edit types',
                onPressed: () => showVisitTypeManager(context),
              ),
          ],
        ),
        const SizedBox(height: CruSpace.s8),
        DentalChipWrap<VisitTemplate?>(
          options: [null, ...templates],
          label: (t) => t?.name ?? 'Usual',
          isSelected: (t) => t?.id == selected?.id,
          onTap: onSelected,
        ),
      ],
    );
  }
}

/// The clinic's own visit types: add, rename, change headings, delete.
Future<void> showVisitTypeManager(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _Manager(),
);

class _Manager extends ConsumerWidget {
  const _Manager();

  void _edit(BuildContext context, VisitTemplate t, {required bool isNew}) =>
      showDialog<void>(
        context: context,
        builder: (_) => _Editor(template: t, isNew: isNew),
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    VisitTemplate t,
  ) async {
    final ok = await confirmDental(
      context,
      title: 'Delete this visit type?',
      body: '"${t.name}" is removed. Notes already written stay as they are.',
      action: 'Delete',
    );
    if (!ok) return;
    try {
      await ref.read(visitTemplateStoreProvider).delete(t.id);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text("Couldn't delete it. Try again.")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final templates = ref.watch(visitTemplatesProvider);
    return DentalPanelDialog(
      title: 'Visit types',
      leading: const CruIconTile(icon: CruIcons.fileText),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, t) in templates.indexed) ...[
            if (i > 0) const CruSeparator(indent: CruSpace.s12),
            DentalListRow(
              semanticLabel: t.name,
              onTap: t.builtIn
                  ? null
                  : () => _edit(context, t, isNew: false),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: CruType.callout.tint(c.label)),
                        Text(
                          t.headings.join(', '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: CruType.subhead.tint(c.label2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  if (t.builtIn)
                    CruCapsuleButton(
                      label: 'Copy',
                      semanticLabel: 'Copy ${t.name}',
                      onPressed: () => _edit(
                        context,
                        VisitTemplate(
                          id: const Uuid().v4(),
                          name: t.name,
                          headings: t.headings,
                          specialty: t.specialty,
                        ),
                        isNew: true,
                      ),
                    )
                  else
                    PopupMenuButton<String>(
                      tooltip: 'More',
                      color: c.surface,
                      shape: cruShape(
                        CruRadius.control,
                        side: BorderSide(color: c.hairline),
                      ),
                      onSelected: (action) {
                        if (action == 'edit') {
                          _edit(context, t, isNew: false);
                        } else if (action == 'delete') {
                          _delete(context, ref, t);
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem<String>(
                          value: 'edit',
                          child: Text('Edit', style: CruType.text.tint(c.label)),
                        ),
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Text(
                            'Delete',
                            style: CruType.text.tint(c.redText),
                          ),
                        ),
                      ],
                      child: SizedBox(
                        width: CruSize.squareButton,
                        height: CruSize.squareButton,
                        child: Center(
                          child: CruIcon(
                            CruIcons.more,
                            size: 18,
                            color: c.label2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          CruButton(
            label: 'New visit type',
            icon: CruIcons.plus,
            onPressed: () => _edit(
              context,
              VisitTemplate(
                id: const Uuid().v4(),
                name: '',
                headings: const [],
                specialty: ref.read(visitSpecialtyProvider),
              ),
              isNew: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({required this.template, required this.isNew});

  final VisitTemplate template;
  final bool isNew;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.template.name);
  late final _headings = TextEditingController(
    text: widget.template.headings.join('\n'),
  );
  bool _dirty = false;
  bool _busy = false;
  bool _submitted = false;
  String? _notice;

  @override
  void dispose() {
    _name.dispose();
    _headings.dispose();
    super.dispose();
  }

  List<String> get _lines => [
    for (final l in _headings.text.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  Future<void> _save() async {
    setState(() => _submitted = true);
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await ref
          .read(visitTemplateStoreProvider)
          .save(
            VisitTemplate(
              id: widget.template.id,
              name: _name.text.trim(),
              headings: _lines,
              specialty: widget.template.specialty,
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = "Couldn't save it. Try again.";
      });
    }
  }

  void _edited(String _) {
    if (!_dirty) setState(() => _dirty = true);
  }

  @override
  Widget build(BuildContext context) {
    return CruFormDialog(
      title: widget.isNew ? 'New visit type' : 'Edit visit type',
      leading: const CruIconTile(icon: CruIcons.fileText),
      submitLabel: 'Save',
      onSubmit: _save,
      busy: _busy,
      dirty: _dirty,
      notice: _notice,
      body: Form(
        key: _form,
        autovalidateMode: _submitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruTextField(
              label: 'Name',
              controller: _name,
              autofocus: widget.isNew,
              textCapitalization: TextCapitalization.sentences,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Name the visit type.' : null,
              onChanged: _edited,
            ),
            const SizedBox(height: CruSpace.s16),
            CruTextField(
              label: 'Headings, one on each line',
              controller: _headings,
              maxLines: 10,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              validator: (_) => _lines.isEmpty
                  ? 'Add at least one heading.'
                  : _lines.any((l) => l.length > 40)
                  ? 'Keep each heading under 40 letters.'
                  : null,
              onChanged: _edited,
            ),
          ],
        ),
      ),
    );
  }
}
