import 'dart:async';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';

/// A handwritten session note, read and written up.
class ScannedNote {
  const ScannedNote({
    required this.title,
    required this.notes,
    required this.transcript,
    required this.unclear,
  });

  /// What the session was about, under 8 words.
  final String title;

  /// The clean write-up: headings, "- " lists, blank lines between
  /// sections (the layout `SessionNoteBody` draws).
  final String notes;

  /// What the pages say, line by line, as written.
  final String transcript;

  /// Words, doses or numbers that could not be read for certain.
  final String unclear;
}

/// One line of a supplier's bill.
class BillItem {
  BillItem({
    required this.name,
    required this.category,
    required this.unit,
    required this.quantity,
    this.freeQuantity = 0,
    this.manufacturer = '',
    this.pack = '',
    this.batchNumber = '',
    this.expiryDate,
    this.mrp,
    this.unitPrice,
    this.gstPercent,
    this.amount,
    this.page = 1,
  });

  String name;
  String category;
  String unit;
  int quantity;
  int freeQuantity;
  String manufacturer;

  /// As printed: "10's", "1x15", "100 ml".
  String pack;
  String batchNumber;
  DateTime? expiryDate;
  double? mrp;

  /// Purchase rate for one [unit], before tax.
  double? unitPrice;
  double? gstPercent;
  double? amount;

  /// The scanned page (1-based) the line is printed on.
  int page;

  /// Everything that goes into stock, free goods included.
  int get stockAdded => quantity + freeQuantity;
}

/// A supplier's bill, read for what was bought.
class ScannedBill {
  const ScannedBill({
    required this.supplierName,
    required this.invoiceNumber,
    required this.invoiceDate,
    required this.items,
    required this.total,
    required this.unclear,
  });

  final String supplierName;
  final String invoiceNumber;
  final DateTime? invoiceDate;
  final List<BillItem> items;

  /// The bill's grand total, as printed.
  final double? total;
  final String unclear;
}

/// A result on a report: "Haemoglobin 10.2 g/dL (13–17) low".
class RecordFinding {
  const RecordFinding({
    required this.name,
    required this.value,
    this.unit = '',
    this.range = '',
    this.flag = '',
  });

  final String name;
  final String value;
  final String unit;
  final String range;

  /// 'high', 'low' or '' (normal or not stated).
  final String flag;
}

/// A report, prescription or letter, digitised.
class ScannedRecord {
  const ScannedRecord({
    required this.kind,
    required this.title,
    required this.date,
    required this.source,
    required this.summary,
    required this.findings,
    required this.unclear,
  });

  /// One of [ScanReader.recordKinds].
  final String kind;
  final String title;
  final DateTime? date;

  /// Who issued it: a lab, hospital or doctor.
  final String source;

  /// The write-up: headings, "- " lists, blank lines between sections.
  final String summary;
  final List<RecordFinding> findings;
  final String unclear;
}

/// Why a scan could not be read, in words for the person holding it.
class ScanReadException implements Exception {
  const ScanReadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads scanned pages with Gemini. It reads them the way a person would,
/// from layout and context, not by looking for keywords: every supplier's
/// bill has its own columns and every clinician their own shorthand.
class ScanReader {
  ScanReader({GeminiJsonClient? client})
    : _client = client ?? GeminiJsonClient();

  final GeminiJsonClient _client;

  static const _timeout = Duration(seconds: 120);

  static const recordKinds = [
    'Lab report',
    'Prescription',
    'Imaging report',
    'Discharge summary',
    'Referral letter',
    'Certificate',
    'Insurance',
    'Other',
  ];

  // ───────────────────────── Session notes ─────────────────────────

  static final Schema _noteSchema = Schema.object(
    properties: {
      'transcript': Schema.string(
        description:
            'Everything written on the pages, in reading order, line by '
            'line, as written. Unreadable words as [illegible].',
      ),
      'notes': Schema.string(
        description:
            'The clean session notes: short headings each on their own '
            'line, content under them, a blank line between sections.',
      ),
      'title': Schema.string(
        description: 'What the session was about, in under 8 words.',
      ),
      'unclear': Schema.string(
        description:
            'Words, medicine names, doses or numbers that could not be '
            'read for certain. Empty if everything was clear.',
      ),
    },
    propertyOrdering: const ['transcript', 'notes', 'title', 'unclear'],
  );

  // Pieces shared by the photo prompt and the text prompt, so both write the
  // same layout under the same headings.
  static const _noteHeadings =
      'Presenting complaint, History, Examination, Vitals, Assessment, '
      'Investigations, Treatment given, Medicines, Advice, Follow-up';
  static const _noteLayout =
      'Plain text, no markdown (no #, no **). Each heading on its own line, '
      'its content below, a blank line between sections, "- " for list items '
      '(findings, medicines, advice).';
  static const _keepNumbers =
      'Keep every number exactly (BP, pulse, doses, dates, scores). Keep '
      'left/right as written.';

  static const _noteSystem =
      '''
You read a clinician's handwritten session notes from photographs of the
pages (in page order) and write them up for the patient's record. The
clinician practises in India.

1. transcript: read every word first, faithfully, line by line, exactly as
   written, shorthand included. Write an unreadable word as [illegible].
2. notes: the same content, rewritten as clean, well-phrased clinical
   English a colleague can read at a glance:
   - Expand shorthand: c/o complains of, h/o history of, k/c/o known case
     of, o/e on examination, BD twice daily, TDS three times daily, OD once
     daily, HS at bedtime, SOS when needed, AC/PC before/after food,
     x5d for 5 days, Rx treatment, Ix investigations, Dx diagnosis,
     ↑ raised, ↓ reduced, +ve/-ve positive/negative.
   - Turn fragments into short sentences or bullet points; fix spelling and
     grammar; keep the clinician's meaning exactly.
   - Hindi, Marathi or other Indian-language words: write them in English.
   - $_noteLayout Use only headings the pages have content for, in this
     order: $_noteHeadings.
   - Medicines: one per line — name, strength, dose, frequency, duration,
     only as written.
   - A drawing or marked body chart: one line saying what it shows.
3. Never add anything that is not written: no symptom, finding, diagnosis,
   medicine, dose or advice of your own. $_keepNumbers
4. A medicine name or dose you are not sure of: write your best reading in
   notes and name it in unclear. Never swap in a different medicine.
5. Relative dates ("review after 1 week") are resolved against the session
   date given and written like "29 Oct 2026".
6. title: what the session was about, under 8 words.
7. If the pages are not clinical notes (a bill, a printed form, blank),
   return empty notes and title and say what they are in unclear.
8. Respond ONLY with a JSON object matching the schema.
''';

  Future<ScannedNote> readSessionNote(
    List<ScannedPage> pages, {
    required DateTime sessionDate,
    String clinician = 'a doctor',
  }) async {
    final json = await _read(
      system: _noteSystem,
      prompt:
          'Session date: ${_isoDate(sessionDate)}. The clinician is '
          '$clinician. Read these ${pages.length} handwritten page(s) and '
          'write up the session notes.',
      pages: pages,
      schema: _noteSchema,
    );
    final note = ScannedNote(
      title: _str(json['title']),
      notes: _str(json['notes']),
      transcript: _str(json['transcript']),
      unclear: _str(json['unclear']),
    );
    if (note.notes.isEmpty) {
      throw ScanReadException(
        note.unclear.isEmpty
            ? "These pages don't look like session notes."
            : note.unclear,
      );
    }
    return note;
  }

  // ─────────────── Session notes from text already read ───────────────

  /// What the model gets when a note starts from text (the pages were
  /// already read by "Just extract text"). Same sections and layout as the
  /// photo prompt, but it only sorts: nothing is read, expanded or added.
  static const _noteTextSystem =
      '''
You tidy a clinician's session note that has already been typed or read
from handwriting, for the patient's record. The clinician practises in
India. You only sort and label what the text says. You do not interpret it.

1. notes: the same content, rearranged under headings. $_noteLayout Use only
   headings the text has content for, in this order: $_noteHeadings.
2. Anything you cannot place under one of those headings goes under a last
   heading, "Other notes", copied as written. Never drop a word, a line or a
   number: every part of the text must appear in notes.
3. Copy wording exactly as written: drug names, doses, tooth numbers,
   dates, shorthand and abbreviations stay as they are. Do not expand,
   translate, correct or paraphrase. You may only fix line breaks and
   obvious punctuation so the sections read cleanly.
4. Never add anything that is not in the text: no symptom, finding,
   diagnosis, medicine, dose, date or advice of your own, and no guess at
   what something means. $_keepNumbers Leave a section out when the text has
   nothing for it.
5. title: what the session was about, under 8 words, using only words from
   the text.
6. unclear: anything ambiguous that you were not sure how to place. Empty if
   nothing.
7. If the text is not a clinical note, put all of it under "Other notes".
8. Respond ONLY with a JSON object matching the schema.
''';

  static final Schema _noteTextSchema = Schema.object(
    properties: {
      'notes': Schema.string(
        description:
            'The session notes sorted under short headings, each on its own '
            'line, content under them, a blank line between sections.',
      ),
      'title': Schema.string(
        description: 'What the session was about, in under 8 words.',
      ),
      'unclear': Schema.string(
        description:
            'Anything ambiguous that was hard to place. Empty if nothing.',
      ),
    },
    propertyOrdering: const ['notes', 'title', 'unclear'],
  );

  /// Sorts note text already read and edited under the session-note
  /// headings. Costs no Sarvam credit: Gemini only, text in, no image.
  /// The result's [ScannedNote.transcript] is [text] untouched.
  ///
  /// Throws [AiConsentRequired] when AI is off and [ScanReadException] when
  /// the reply is empty or does not keep every number of [text] (and add
  /// none): the caller then keeps the doctor's text as it is.
  Future<ScannedNote> readNoteText(String text) async {
    final json = await _read(
      system: _noteTextSystem,
      prompt: 'Sort this session note under the headings:\n\n$text',
      schema: _noteTextSchema,
      feature: 'document_text',
    );
    final note = ScannedNote(
      title: _str(json['title']),
      notes: _str(json['notes']),
      transcript: text,
      unclear: _str(json['unclear']),
    );
    if (note.notes.isEmpty || !numbersKept(text, [note.notes, note.title])) {
      throw const ScanReadException("Couldn't sort the text.");
    }
    return note;
  }

  // ───────────────────────── Supplier bills ─────────────────────────

  static final Schema _billSchema = Schema.object(
    properties: {
      'supplierName': Schema.string(
        description: 'The seller: the distributor or pharmacy that issued it.',
      ),
      'invoiceNumber': Schema.string(),
      'invoiceDate': Schema.string(description: 'YYYY-MM-DD, or empty.'),
      'items': Schema.array(
        items: Schema.object(
          properties: {
            'name': Schema.string(
              description:
                  'Product name with strength, without the form prefix: '
                  '"Dolo 650", "Augmentin 625 Duo", "Betadine 5% Solution".',
            ),
            'category': Schema.enumString(
              enumValues: const [
                'Tablet',
                'Capsule',
                'Syrup',
                'Injection',
                'Ointment',
                'Drops',
                'Powder',
                'Consumable',
                'Device',
                'Other',
              ],
            ),
            'unit': Schema.string(
              description:
                  'What quantity counts, singular: strip, bottle, box, '
                  'vial, ampoule, tube, packet, piece.',
            ),
            'pack': Schema.string(
              description: 'Pack size as printed ("10\'s", "1x15", "100ml").',
            ),
            'manufacturer': Schema.string(),
            'quantity': Schema.integer(description: 'Billed quantity.'),
            'freeQuantity': Schema.integer(
              description: 'Free / scheme / bonus quantity, 0 if none.',
            ),
            'batchNumber': Schema.string(),
            'expiryDate': Schema.string(
              description:
                  'YYYY-MM-DD. MM/YY on the bill means the last day of '
                  'that month. Empty if not printed.',
            ),
            'mrp': Schema.number(nullable: true),
            'unitPrice': Schema.number(
              nullable: true,
              description:
                  'Purchase rate for one unit before tax (Rate / PTR / '
                  'PTS). If only the line amount is printed, amount ÷ '
                  'quantity.',
            ),
            'gstPercent': Schema.number(nullable: true),
            'amount': Schema.number(nullable: true),
            'page': Schema.integer(
              description: 'Which page (1-based) the line is on.',
            ),
          },
          propertyOrdering: const [
            'name',
            'category',
            'unit',
            'pack',
            'manufacturer',
            'quantity',
            'freeQuantity',
            'batchNumber',
            'expiryDate',
            'mrp',
            'unitPrice',
            'gstPercent',
            'amount',
            'page',
          ],
        ),
      ),
      'total': Schema.number(
        nullable: true,
        description: 'Grand total payable, as printed.',
      ),
      'unclear': Schema.string(
        description: 'Anything that could not be read for certain.',
      ),
    },
    propertyOrdering: const [
      'supplierName',
      'invoiceNumber',
      'invoiceDate',
      'items',
      'total',
      'unclear',
    ],
  );

  static const _billSystem = '''
You read a purchase bill from a pharmaceutical distributor, chemist or
medical supplier in India (usually a GST tax invoice), photographed page
by page, and list what was bought so it can be added to a clinic's stock.

Every supplier lays out its bill differently. Work out what each column
means from its header and from the values in it, not from its position:
the same thing may be headed Qty / Quantity / Billed, Free / Sch / Bonus,
Pack / Packing / Unit, Batch / B.No / Lot, Exp / Expiry, MRP, Rate / PTR /
PTS / Price, Disc %, GST % / CGST + SGST / IGST, Amount / Net / Value, HSN,
Mfr / Mfg / Company. Columns may be missing, merged or handwritten.

1. One item per product line. Leave out everything that is not a product:
   totals, sub-totals, tax summaries, discounts, round off, freight,
   previous balance, scheme notes.
2. name: the product as a clinic would call it, with strength, without a
   form prefix like TAB, CAP, SYP, INJ (that goes in category). Write it in
   normal capitalisation ("Pan 40", not "PAN-40 TAB").
3. category from the form (TAB → Tablet, CAP → Capsule, SYP/SUSP →
   Syrup, INJ → Injection, OINT/CREAM/GEL → Ointment, DROP → Drops). Gloves,
   syringes, cotton, bandages, masks → Consumable. Instruments → Device.
4. unit and quantity: count what was billed — strips, bottles, boxes,
   vials, pieces — as the bill counts it. Free goods go in freeQuantity.
5. expiryDate: MM/YY or MM/YYYY becomes the last day of that month.
6. unitPrice: the purchase rate for one unit before tax. Keep MRP separate.
   Never use MRP as unitPrice.
7. Numbers exactly as printed. If a value is unreadable, leave it empty or
   null and name it in unclear — never guess a batch number.
8. page: which photographed page the line is on, counting from 1.
9. If this is not a purchase bill, return no items and say what it is in
   unclear.
10. Respond ONLY with a JSON object matching the schema.
''';

  Future<ScannedBill> readBill(List<ScannedPage> pages) async {
    final json = await _read(
      system: _billSystem,
      prompt:
          'Read this ${pages.length}-page bill and list every product '
          'bought.',
      pages: pages,
      schema: _billSchema,
    );
    final items = <BillItem>[
      for (final raw in (json['items'] as List?) ?? const [])
        if (raw is Map && _str(raw['name']).isNotEmpty)
          BillItem(
            name: _str(raw['name']),
            category: _str(raw['category']).isEmpty
                ? 'Other'
                : _str(raw['category']),
            unit: _str(raw['unit']).isEmpty ? 'piece' : _str(raw['unit']),
            pack: _str(raw['pack']),
            manufacturer: _str(raw['manufacturer']),
            quantity: _int(raw['quantity']),
            freeQuantity: _int(raw['freeQuantity']),
            batchNumber: _str(raw['batchNumber']),
            expiryDate: _date(raw['expiryDate']),
            mrp: _num(raw['mrp']),
            unitPrice: _num(raw['unitPrice']),
            gstPercent: _num(raw['gstPercent']),
            amount: _num(raw['amount']),
            page: _int(raw['page']).clamp(1, pages.length),
          ),
    ];
    final bill = ScannedBill(
      supplierName: _str(json['supplierName']),
      invoiceNumber: _str(json['invoiceNumber']),
      invoiceDate: _date(json['invoiceDate']),
      items: items,
      total: _num(json['total']),
      unclear: _str(json['unclear']),
    );
    if (items.isEmpty) {
      throw ScanReadException(
        bill.unclear.isEmpty
            ? 'No items were found on this bill.'
            : bill.unclear,
      );
    }
    return bill;
  }

  // ───────────────────────── Patient records ─────────────────────────

  static final Schema _recordSchema = Schema.object(
    properties: {
      'kind': Schema.enumString(enumValues: recordKinds),
      'title': Schema.string(
        description:
            'A file name a doctor would recognise: "CBC report, Metropolis '
            'Labs", "Discharge summary, Ruby Hall".',
      ),
      'date': Schema.string(description: 'Date of the document, YYYY-MM-DD.'),
      'source': Schema.string(
        description: 'Who issued it: lab, hospital, clinic or doctor.',
      ),
      'summary': Schema.string(
        description:
            'The write-up: short headings each on their own line, content '
            'below, a blank line between sections.',
      ),
      'findings': Schema.array(
        items: Schema.object(
          properties: {
            'name': Schema.string(),
            'value': Schema.string(),
            'unit': Schema.string(),
            'range': Schema.string(description: 'Reference range as printed.'),
            'flag': Schema.enumString(
              enumValues: const ['high', 'low', 'normal'],
            ),
          },
          propertyOrdering: const ['name', 'value', 'unit', 'range', 'flag'],
        ),
      ),
      'unclear': Schema.string(),
    },
    propertyOrdering: const [
      'kind',
      'title',
      'date',
      'source',
      'summary',
      'findings',
      'unclear',
    ],
  );

  static const _recordSystem = '''
You digitise a medical document for a patient's record in an Indian
clinic: a lab report, prescription, imaging report, discharge summary,
referral letter, certificate or similar, photographed page by page. It may
be printed or handwritten.

1. kind: what the document is. title: a short name a doctor would
   recognise in a file list (type plus issuer, e.g. "Lipid profile, Dr Lal
   PathLabs"). date: the report or issue date. source: who issued it.
2. summary: plain text, no markdown. Each heading on its own line, content
   below, a blank line between sections, "- " for list items. Write what
   the document says, clearly — for a report: what was tested and the
   impression or conclusion; for a prescription: diagnosis, each medicine
   with dose, frequency and duration, advice; for a discharge summary:
   diagnosis, course, procedures, medicines at discharge, follow-up.
   Expand shorthand (BD, TDS, OD, c/o, h/o).
3. findings: every measured result with its value, unit, reference range
   and flag (high / low when the value is outside the range or marked H/L,
   otherwise empty). Lab reports only; empty for other kinds.
4. Never add an interpretation, diagnosis or advice the document does not
   state. Keep every number exactly as printed.
5. Anything unreadable: leave it out and name it in unclear.
6. Respond ONLY with a JSON object matching the schema.
''';

  Future<ScannedRecord> readRecord(List<ScannedPage> pages) async {
    final json = await _read(
      system: _recordSystem,
      prompt: 'Digitise this ${pages.length}-page document.',
      pages: pages,
      schema: _recordSchema,
    );
    return _recordFrom(json);
  }

  static ScannedRecord _recordFrom(Map<String, dynamic> json) {
    final kind = _str(json['kind']);
    return ScannedRecord(
      kind: recordKinds.contains(kind) ? kind : 'Other',
      title: _str(json['title']),
      date: _date(json['date']),
      source: _str(json['source']),
      summary: _str(json['summary']),
      findings: [
        for (final raw in (json['findings'] as List?) ?? const [])
          if (raw is Map && _str(raw['name']).isNotEmpty)
            RecordFinding(
              name: _str(raw['name']),
              value: _str(raw['value']),
              unit: _str(raw['unit']),
              range: _str(raw['range']),
              flag: _str(raw['flag']) == 'normal' ? '' : _str(raw['flag']),
            ),
      ],
      unclear: _str(json['unclear']),
    );
  }

  /// What the model gets when a record starts from text (the pages were
  /// already read by "Just extract text"). Same fields as the photo prompt;
  /// it only sorts and labels.
  static const _recordTextSystem = '''
You file a medical document for a patient's record in an Indian clinic. The
document has already been read from the paper (a lab report, prescription,
imaging report, discharge summary, referral letter, certificate or
similar) and the text may have been corrected by the clinician. You only
sort and label what the text says. You do not interpret it.

1. kind: what the document is. title: a short name a doctor would recognise
   in a file list (type plus issuer, e.g. "Lipid profile, Dr Lal PathLabs"),
   using only words from the text. date: the report or issue date as
   YYYY-MM-DD, empty if the text has none. source: who issued it, empty if
   the text does not say.
2. summary: the text sorted under short headings. Plain text, no markdown.
   Each heading on its own line, content below, a blank line between
   sections, "- " for list items. Anything you cannot place goes under a
   last heading, "Other", copied as written. Never drop a word, a line or a
   number: every part of the text must appear in summary or findings.
3. findings: every measured result with its value, unit, reference range
   and flag (high / low only when the text marks it H/L or the value is
   outside the range printed beside it, otherwise empty). Lab reports only;
   empty for other kinds. Values copied exactly as written.
4. Copy wording exactly as written: drug names, doses, tooth numbers,
   dates, shorthand and abbreviations stay as they are. Do not expand,
   translate, correct or paraphrase.
5. Never add an interpretation, diagnosis, advice, medicine, number or date
   the text does not state. Leave a field empty when the text has nothing
   for it.
6. unclear: anything ambiguous that you were not sure how to place. Empty if
   nothing.
7. Respond ONLY with a JSON object matching the schema.
''';

  /// Sorts record text already read and edited into the same fields the
  /// photo read gives. Costs no Sarvam credit: Gemini only, text in, no
  /// image.
  ///
  /// Throws [AiConsentRequired] when AI is off and [ScanReadException] when
  /// the reply is empty or does not keep every number of [text] (and add
  /// none): the caller then keeps the doctor's text as it is.
  Future<ScannedRecord> readRecordText(String text) async {
    final json = await _read(
      system: _recordTextSystem,
      prompt: 'File this document text:\n\n$text',
      schema: _recordSchema,
      feature: 'document_text',
    );
    final record = _recordFrom(json);
    final outputs = [
      record.title,
      record.source,
      record.summary,
      for (final f in record.findings) ...[f.name, f.value, f.unit, f.range],
    ];
    if ((record.summary.isEmpty && record.findings.isEmpty) ||
        !numbersKept(text, outputs, date: record.date)) {
      throw const ScanReadException("Couldn't sort the text.");
    }
    return record;
  }

  /// True when [outputs] hold the numbers of [input] and no others. A
  /// sorting pass moves words around but never changes a dose, a tooth
  /// number or a value; this catches a reply that did. [date] is the
  /// separate date field of a record, whose parts may stand in for a date
  /// written out in the text.
  @visibleForTesting
  static bool numbersKept(
    String input,
    List<String> outputs, {
    DateTime? date,
  }) {
    final want = _numbers(input);
    final got = _numbers(outputs.join('\n'));
    if (date != null) {
      got.addAll([
        '${date.year}',
        '${date.year % 100}',
        '${date.month}',
        '${date.day}',
      ]);
    }
    return want.every(got.contains) &&
        got.every((n) => want.contains(n) || _datePart(n, date));
  }

  static bool _datePart(String n, DateTime? date) =>
      date != null &&
      {
        '${date.year}',
        '${date.year % 100}',
        '${date.month}',
        '${date.day}',
      }.contains(n);

  static Set<String> _numbers(String s) => {
    for (final m in RegExp(r'\d+(?:\.\d+)?').allMatches(s))
      m.group(0)!.contains('.')
          ? m.group(0)!
          : '${int.tryParse(m.group(0)!) ?? m.group(0)}',
  };

  // ───────────────────────── Plumbing ─────────────────────────

  Future<Map<String, dynamic>> _read({
    required String system,
    required String prompt,
    List<ScannedPage> pages = const [],
    required Schema schema,
    String feature = 'document_scan',
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    final images = [for (final p in pages) p.jpeg];
    try {
      return await _client.generateJson(
        systemPrompt: system,
        prompt: prompt,
        images: images,
        schema: schema,
        maxOutputTokens: 16384,
        timeout: _timeout,
        feature: feature,
        // Reading a scan is reading names and numbers; they are the output.
        scrub: false,
      );
    } on FormatException {
      // A truncated or chatty reply: once more, firmly.
      try {
        return await _client.generateJson(
          systemPrompt: system,
          prompt: '$prompt Respond ONLY with a valid JSON object.',
          images: images,
          schema: schema,
          maxOutputTokens: 16384,
          timeout: _timeout,
          feature: feature,
          scrub: false,
        );
      } catch (e) {
        throw _explain(e);
      }
    } catch (e) {
      throw _explain(e);
    }
  }

  static ScanReadException _explain(Object e) {
    debugPrint('[ScanReader] $e');
    if (e is ScanReadException) return e;
    if (e is TimeoutException || (e is GatewayException && e.isTimeout)) {
      return const ScanReadException(
        'Reading the scan took too long. Check the connection and try again.',
      );
    }
    if (e is GatewayException) {
      if (e.isQuota) {
        return const ScanReadException(
          'The AI is busy right now. Try again in a minute.',
        );
      }
      if (e.isDisabled || e.isUnauthenticated || e.isForbidden) {
        return const ScanReadException(
          "The AI isn't set up for this clinic yet.",
        );
      }
    }
    if (e is GeminiHttpException) {
      if (e.isQuota) {
        return const ScanReadException(
          'The AI is busy right now. Try again in a minute.',
        );
      }
      if (e.isNotConfigured) {
        return const ScanReadException(
          "The AI isn't set up for this clinic yet.",
        );
      }
    }
    return const ScanReadException(
      "Couldn't read the scan. Check the connection and try again.",
    );
  }

  static String _isoDate(DateTime d) => d.toIso8601String().split('T').first;

  static String _str(Object? v) => v is String ? v.trim() : '';

  static int _int(Object? v) => v is num ? v.round() : 0;

  static double? _num(Object? v) => v is num && v > 0 ? v.toDouble() : null;

  static DateTime? _date(Object? v) {
    final s = _str(v);
    if (s.isEmpty) return null;
    return DateTime.tryParse(s);
  }
}
