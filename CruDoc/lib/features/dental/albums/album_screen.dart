import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/features/dental/albums/album_items.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _notHere = 'Not on this device yet';

String _date(DateTime? d) => d == null ? 'No date' : DentalFormat.date(d);

String _caption(AlbumItem i, ToothNumbering n) => [
  if (i.name.isNotEmpty) i.name,
  if (i.teeth.isNotEmpty)
    'Tooth ${i.teeth.map((t) => toothLabel('$t', n)).join(', ')}',
].join(' · ');

/// All of one patient's photos by visit, with a large view and a two-photo
/// comparison. X-rays are not shown. Changes nothing.
class PatientAlbumScreen extends ConsumerStatefulWidget {
  const PatientAlbumScreen({super.key, required this.patientId});

  final String patientId;

  static Future<void> open(BuildContext context, String patientId) =>
      Navigator.of(context, rootNavigator: true).push(
        CruPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => PatientAlbumScreen(patientId: patientId),
        ),
      );

  @override
  ConsumerState<PatientAlbumScreen> createState() => _PatientAlbumScreenState();
}

class _PatientAlbumScreenState extends ConsumerState<PatientAlbumScreen> {
  AlbumFilter _filter = albumAll;

  /// Ids picked to compare; null when not comparing.
  List<String>? _picked;

  void _tap(AlbumItem item, List<AlbumItem> shown, List<AlbumItem> all) {
    final picked = _picked;
    if (picked == null) {
      Navigator.of(context).push(
        CruPageRoute<void>(
          builder: (_) => _LargeView(items: shown, start: shown.indexOf(item)),
        ),
      );
      return;
    }
    setState(() {
      if (!picked.remove(item.id)) picked.add(item.id);
    });
    if (picked.length < 2) return;
    // Picks can be across filters, so look in everything.
    final pair = [for (final id in picked) all.firstWhere((i) => i.id == id)];
    final [a, b] = pair;
    if (a.date != null && b.date != null && b.date!.isBefore(a.date!)) {
      pair.insert(0, pair.removeLast());
    }
    setState(() => _picked = null);
    Navigator.of(
      context,
    ).push(CruPageRoute<void>(builder: (_) => _CompareView(pair[0], pair[1])));
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(clinicCanProvider(ClinicPermission.clinicalView))) {
      return const _Page(
        title: 'Photos',
        child: _Line('Your role does not include clinical records.'),
      );
    }
    final album = ref.watch(patientAlbumProvider(widget.patientId));
    final items = album.value;
    final picking = _picked != null;
    return _Page(
      title: picking ? 'Pick two photos' : 'Photos',
      trailing: (items?.length ?? 0) < 2
          ? null
          : CruCapsuleButton(
              label: picking ? 'Cancel' : 'Compare',
              kind: CruCapsuleKind.surface,
              height: CruSize.control,
              onPressed: () => setState(() => _picked = picking ? null : []),
            ),
      child: items == null
          ? album.hasError
                ? const _Line("Couldn't load the photos.")
                : const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const _Line('No photos for this patient yet.')
          : _grid(items),
    );
  }

  Widget _grid(List<AlbumItem> items) {
    final c = context.cru;
    final phone = cruIsPhone(context);
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final filters = albumFilters(items);
    final filter = filters.contains(_filter) ? _filter : albumAll;
    final days = albumDays(albumFiltered(items, filter));
    final shown = [for (final d in days) ...d.items];
    final side = phone ? CruSpace.s16 : CruSpace.s32;
    final gap = phone ? CruSpace.s4 : CruSpace.s8;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (filters.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(side, CruSpace.s8, side, CruSpace.s4),
            child: Row(
              spacing: CruSpace.s8,
              children: [
                for (final f in filters)
                  DentalChoiceChip(
                    label: f.tooth != null
                        ? 'Tooth ${toothLabel('${f.tooth}', numbering)}'
                        : f.view ?? 'All',
                    selected: f == filter,
                    tabular: true,
                    onSurface: true,
                    onTap: () => setState(() => _filter = f),
                  ),
              ],
            ),
          ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              for (final day in days) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    side,
                    CruSpace.s20,
                    side,
                    CruSpace.s8,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Semantics(
                      header: true,
                      child: Text(
                        _date(day.day),
                        style: CruType.headline.tabular.tint(c.label),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: phone ? 136 : 184,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                    ),
                    itemCount: day.items.length,
                    itemBuilder: (context, n) {
                      final item = day.items[n];
                      final caption = _caption(item, numbering);
                      return _Tile(
                        key: ValueKey(item.id),
                        item: item,
                        label:
                            '${caption.isEmpty ? 'Photo' : caption}, '
                            '${_date(item.date)}',
                        picked: _picked?.contains(item.id) ?? false,
                        onTap: () => _tap(item, shown, items),
                      );
                    },
                  ),
                ),
              ],
              const SliverPadding(
                padding: EdgeInsets.only(bottom: CruSpace.s32),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final side = cruIsPhone(context) ? CruSpace.s16 : CruSpace.s32;
    return Scaffold(
      backgroundColor: c.canvas,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: c.isEvening
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(side, CruSpace.s8, side, 0),
                child: Row(
                  children: [
                    FloatingRound(
                      icon: CruIcons.close,
                      label: 'Close',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.headline.tabular.tint(c.label),
                      ),
                    ),
                    ?trailing,
                  ],
                ),
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(CruSpace.s24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: CruType.subhead.tint(context.cru.label2),
      ),
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.item,
    required this.label,
    required this.picked,
    required this.onTap,
  });

  final AlbumItem item;
  final String label;
  final bool picked;
  final VoidCallback onTap;

  Widget _words(BuildContext context, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(CruSpace.s8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: CruType.caption.tint(context.cru.label2),
      ),
    ),
  );

  Widget _picture(BuildContext context, double width) {
    Widget broken(BuildContext context, Object _, StackTrace? _) =>
        _words(context, "Can't show this picture");
    // Decoded near tile size, so many photos stay light. The extra half
    // keeps a landscape photo sharp when cropped to the square.
    final cache = (width * 1.5 * MediaQuery.devicePixelRatioOf(context))
        .round();
    if (item.path != null) {
      return Image.file(
        File(item.path!),
        fit: BoxFit.cover,
        cacheWidth: cache,
        errorBuilder: broken,
      );
    }
    if (item.thumb.isEmpty) return _words(context, _notHere);
    try {
      return Image.memory(
        base64Decode(item.thumb),
        fit: BoxFit.cover,
        errorBuilder: broken,
      );
    } on FormatException {
      return _words(context, _notHere);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: picked,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CruRadius.control),
            border: Border.all(
              color: picked || hovered ? c.label : c.hairline,
              width: picked ? 3 : 1,
            ),
          ),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              fit: StackFit.expand,
              children: [
                _picture(context, box.maxWidth),
                if (picked)
                  Positioned(
                    top: CruSpace.s8,
                    right: CruSpace.s8,
                    child: CircleAvatar(
                      radius: CruSpace.s12,
                      backgroundColor: c.label,
                      child: CruIcon(
                        CruIcons.check,
                        size: CruSpace.s16,
                        color: c.surface,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The photo as large as it fits, zoomable; words when it isn't here.
class _Full extends StatelessWidget {
  const _Full(this.item);

  final AlbumItem item;

  @override
  Widget build(BuildContext context) {
    if (item.path == null) return const _Line(_notHere);
    return InteractiveViewer(
      maxScale: 8,
      child: SizedBox.expand(
        child: Image.file(
          File(item.path!),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const _Line("Can't show this picture"),
        ),
      ),
    );
  }
}

class _Words extends ConsumerWidget {
  const _Words(this.item);

  final AlbumItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final caption = _caption(
      item,
      ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_date(item.date), style: CruType.callout.w600.tint(c.label)),
        if (caption.isNotEmpty)
          Text(
            caption,
            textAlign: TextAlign.center,
            style: CruType.caption.tint(c.label2),
          ),
      ],
    );
  }
}

class _LargeView extends StatefulWidget {
  const _LargeView({required this.items, required this.start});

  final List<AlbumItem> items;
  final int start;

  @override
  State<_LargeView> createState() => _LargeViewState();
}

class _LargeViewState extends State<_LargeView> {
  late final _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int step) {
    final to = _at + step;
    if (to < 0 || to >= widget.items.length) return;
    final time = CruMotion.of(context, CruMotion.pane);
    if (time == Duration.zero) {
      _pages.jumpToPage(to);
    } else {
      _pages.animateToPage(to, duration: time, curve: CruMotion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    // A mouse cannot swipe, so wide screens get arrows.
    Widget arrow(CruIconData icon, String label, int step, bool on) =>
        CruIconButton(
          icon: icon,
          semanticLabel: label,
          tooltip: label,
          onPressed: on ? () => _go(step) : null,
        );
    final phone = cruIsPhone(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: _Page(
          title: '${_at + 1} of $count',
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (!phone)
                      arrow(
                        CruIcons.chevronLeft,
                        'Previous photo',
                        -1,
                        _at > 0,
                      ),
                    Expanded(
                      child: PageView.builder(
                        controller: _pages,
                        onPageChanged: (i) => setState(() => _at = i),
                        itemCount: count,
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.all(CruSpace.s12),
                          child: _Full(widget.items[i]),
                        ),
                      ),
                    ),
                    if (!phone)
                      arrow(
                        CruIcons.chevronRight,
                        'Next photo',
                        1,
                        _at < count - 1,
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(CruSpace.s16),
                child: _Words(widget.items[_at]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two photos, older first: beside each other, or one above the other on an
/// upright phone where halves would be too narrow.
class _CompareView extends StatelessWidget {
  const _CompareView(this.first, this.second);

  final AlbumItem first;
  final AlbumItem second;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    Widget half(AlbumItem i) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Column(
          children: [
            _Words(i),
            const SizedBox(height: CruSpace.s8),
            Expanded(child: _Full(i)),
          ],
        ),
      ),
    );
    return _Page(
      title: 'Compare',
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Flex(
          direction: size.width < size.height ? Axis.vertical : Axis.horizontal,
          children: [half(first), half(second)],
        ),
      ),
    );
  }
}
