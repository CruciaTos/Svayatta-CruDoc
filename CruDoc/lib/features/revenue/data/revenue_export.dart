import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/patients/data/patient_export.dart';
import 'package:doctor_management_app/features/patients/data/patient_import.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_bill.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

/// One sheet of the CA export. Cells are text or numbers (numbers stay
/// numbers in Excel so the CA can sum them).
class ExportSheet {
  const ExportSheet(this.name, this.rows);

  final String name;
  final List<List<Object>> rows;
}

/// A column of the Transactions sheet. To add one later (payment mode,
/// category), append a definition to [kTransactionColumns].
class ExportColumn<T> {
  const ExportColumn(this.header, this.value);

  final String header;
  final Object Function(T row) value;
}

final _date = DateFormat('dd/MM/yyyy');

/// Columns of the Transactions sheet, in order.
final List<ExportColumn<RevenueEntry>> kTransactionColumns = [
  ExportColumn('Date', (e) => _date.format(e.date)),
  ExportColumn(
    'Type',
    (e) => e.kind == TransactionKind.expense ? 'Expense' : 'Income',
  ),
  ExportColumn('Patient / payer', (e) => e.payer ?? ''),
  ExportColumn('Description', (e) => e.description),
  ExportColumn('Amount (INR)', (e) => e.amount),
  ExportColumn(
    'Paid by',
    (e) => PaymentMode.fromValue(e.paymentMode)?.label ?? '',
  ),
  ExportColumn(
    'Category',
    (e) => ExpenseCategory.fromValue(e.category)?.label ?? '',
  ),
  ExportColumn('Treatment', (e) => e.procedure ?? ''),
];

/// The month's figures for the totals block.
class MonthTotals {
  const MonthTotals({
    required this.collected,
    required this.expenses,
    required this.gstCollected,
    required this.invoiceCount,
  });

  final double collected;
  final double expenses;

  /// GST on the paid share of the month's invoices.
  final double gstCollected;
  final int invoiceCount;

  double get net => collected - expenses;
}

/// Everything the export holds for one month.
class RevenueExport {
  const RevenueExport({required this.sheets, required this.totals});

  final List<ExportSheet> sheets;
  final MonthTotals totals;
}

bool _inMonth(DateTime d, DateTime month) =>
    d.year == month.year && d.month == month.month;

/// The months an export can offer, newest first, going back [count] months
/// from [now].
List<DateTime> exportMonths(DateTime now, {int count = 12}) => [
  for (var i = 0; i < count; i++) DateTime(now.year, now.month - i),
];

String monthLabel(DateTime m) => DateFormat('MMMM yyyy').format(m);

/// Builds the sheets for [month] from the raw entries and invoices.
RevenueExport buildRevenueExport({
  required List<RevenueEntry> entries,
  required List<InvoiceModel> invoices,
  required DateTime month,
  String clinicName = '',
}) {
  final txns =
      entries.where((e) => !e.isDeleted && _inMonth(e.date, month)).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
  final bills =
      invoices.where((i) => _inMonth(i.date, month)).toList()
        ..sort((a, b) => a.date.compareTo(b.date));

  final transactions = <List<Object>>[
    [for (final c in kTransactionColumns) c.header],
    for (final e in txns) [for (final c in kTransactionColumns) c.value(e)],
  ];

  var collected = 0.0;
  var expenses = 0.0;
  for (final e in txns) {
    if (e.kind == TransactionKind.expense) {
      expenses += e.amount;
    } else {
      collected += e.amount;
    }
  }

  var gst = 0.0;
  var counted = 0;
  final invoiceRows = <List<Object>>[
    [
      'Invoice no',
      'Date',
      'Patient',
      'Status',
      'Taxable value (INR)',
      'GST (INR)',
      'Discount (INR)',
      'Total (INR)',
      'Paid (INR)',
    ],
  ];
  for (final inv in bills) {
    final bill = inv.bill;
    double taxable;
    double tax;
    double discount;
    double total;
    double paid;
    if (bill.items.isEmpty) {
      // A bill with no itemised lines: the stored amount is all there is.
      taxable = inv.amount;
      tax = 0;
      discount = 0;
      total = inv.amount;
      paid = inv.isPaid ? inv.amount : 0;
    } else {
      final t = InvoiceTotals.of(bill);
      taxable = t.subtotal / 100;
      tax = t.tax / 100;
      discount = t.discount / 100;
      total = t.grand / 100;
      paid = t.paid / 100;
    }
    if (!inv.isCancelled) {
      counted++;
      if (total > 0) gst += tax * (paid / total).clamp(0.0, 1.0);
    }
    invoiceRows.add([
      inv.invoiceNumber,
      _date.format(inv.date),
      inv.patientName,
      inv.status,
      taxable,
      tax,
      discount,
      total,
      paid,
    ]);
  }

  final totals = MonthTotals(
    collected: collected,
    expenses: expenses,
    gstCollected: gst,
    invoiceCount: counted,
  );

  final summary = <List<Object>>[
    ['Month', monthLabel(month)],
    if (clinicName.trim().isNotEmpty) ['Clinic', clinicName.trim()],
    ['Collected (INR)', totals.collected],
    ['Expenses (INR)', totals.expenses],
    ['Net (INR)', totals.net],
    ['GST collected, paid share of invoices (INR)', totals.gstCollected],
    ['Invoices (not cancelled)', totals.invoiceCount],
  ];

  return RevenueExport(
    sheets: [
      ExportSheet('Transactions', transactions),
      ExportSheet('Invoices', invoiceRows),
      ExportSheet('Summary', summary),
    ],
    totals: totals,
  );
}

String revenueExportFileName(DateTime month, ExportFormat format) =>
    'CruDoc revenue ${DateFormat('yyyy-MM').format(month)}.${format.extension}';

String _text(Object v) => v is double ? v.toStringAsFixed(2) : '$v';

/// The file's bytes: a workbook with a tab per sheet, or one CSV with each
/// sheet under its own title line.
Uint8List encodeRevenueExport(List<ExportSheet> sheets, ExportFormat format) {
  if (format == ExportFormat.csv) {
    final rows = <List<String>>[];
    for (final s in sheets) {
      if (rows.isNotEmpty) rows.add(const []);
      rows.add([s.name]);
      for (final r in s.rows) {
        rows.add([for (final c in r) _text(c)]);
      }
    }
    return csvBytes(rows);
  }
  return _writeWorkbook(sheets);
}

String _escape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _letters(int index) {
  var n = index + 1;
  var s = '';
  while (n > 0) {
    final r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

String _sheetXml(List<List<Object>> rows) {
  final sb = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>',
  );
  for (var r = 0; r < rows.length; r++) {
    sb.write('<row r="${r + 1}">');
    for (var c = 0; c < rows[r].length; c++) {
      final v = rows[r][c];
      final ref = '${_letters(c)}${r + 1}';
      if (v is num) {
        sb.write('<c r="$ref"><v>$v</v></c>');
      } else {
        final s = '$v';
        if (s.isEmpty) continue;
        sb.write(
          '<c r="$ref" t="inlineStr"><is>'
          '<t xml:space="preserve">${_escape(s)}</t></is></c>',
        );
      }
    }
    sb.write('</row>');
  }
  sb.write('</sheetData></worksheet>');
  return sb.toString();
}

Uint8List _writeWorkbook(List<ExportSheet> sheets) {
  const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  const relNs = 'http://schemas.openxmlformats.org/package/2006/relationships';
  final types = StringBuffer(
    '$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>',
  );
  final names = StringBuffer();
  final rels = StringBuffer('$head<Relationships xmlns="$relNs">');
  final archive = Archive();
  for (var i = 0; i < sheets.length; i++) {
    final n = i + 1;
    types.write(
      '<Override PartName="/xl/worksheets/sheet$n.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    );
    names.write(
      '<sheet name="${_escape(sheets[i].name)}" sheetId="$n" r:id="rId$n"/>',
    );
    rels.write(
      '<Relationship Id="rId$n" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$n.xml"/>',
    );
    archive.addFile(
      ArchiveFile.string('xl/worksheets/sheet$n.xml', _sheetXml(sheets[i].rows)),
    );
  }
  types.write('</Types>');
  rels.write('</Relationships>');
  archive
    ..addFile(ArchiveFile.string('[Content_Types].xml', types.toString()))
    ..addFile(
      ArchiveFile.string(
        '_rels/.rels',
        '$head<Relationships xmlns="$relNs">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
            '</Relationships>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'xl/workbook.xml',
        '$head<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
            'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            '<sheets>$names</sheets></workbook>',
      ),
    )
    ..addFile(ArchiveFile.string('xl/_rels/workbook.xml.rels', rels.toString()));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
