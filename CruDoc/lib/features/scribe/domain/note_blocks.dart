/// A session note read as headed blocks: a short first line followed by more
/// lines is its heading, the same way the note screen shows it.
class NoteBlock {
  const NoteBlock(this.heading, this.lines);

  /// Empty for text with no heading.
  final String heading;
  final List<String> lines;
}

List<NoteBlock> noteBlocks(String notes) {
  final out = <NoteBlock>[];
  for (final raw in notes.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'))) {
    final lines = [
      for (final l in raw.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    if (lines.isEmpty) continue;
    final first = lines.first;
    final headed =
        lines.length > 1 && first.length <= 40 && !first.startsWith('-');
    out.add(
      NoteBlock(
        headed ? first.replaceFirst(RegExp(r':$'), '') : '',
        headed ? lines.sublist(1) : lines,
      ),
    );
  }
  return out;
}

String noteText(Iterable<NoteBlock> blocks) => [
  for (final b in blocks)
    if (b.lines.isNotEmpty) [?_orNull(b.heading), ...b.lines].join('\n'),
].join('\n\n');

String? _orNull(String s) => s.isEmpty ? null : s;
