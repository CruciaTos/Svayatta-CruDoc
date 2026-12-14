import 'package:firebase_auth/firebase_auth.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_case_models.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

num? _num(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v is num) return v;
  if (v is String) return num.tryParse(v.trim());
  return null;
}

DateTime? _date(Map<String, Object?> a, String k) {
  final s = _str(a, k);
  if (s == null) return null;
  final d = DateTime.tryParse(s);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

final _payModes = [for (final m in PaymentMode.values) m.value];

/// Edit and delete tools for records the person already has: revenue,
/// invoices, stock, campaigns, dental catalog and plan, homeopathy case
/// sheet, lab cases, leave, and the low-end switch.
List<AiTool> recordsAdminTools() => [
  // ---------------------------------------------------------------- billing
  AiTool(
    name: 'update_revenue_entry',
    description:
        'Correct an existing revenue entry: amount, description, payer, '
        'payment mode or date. Send only the fields to change. Get entryId '
        'from get_recent_revenue.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.revenue,
    params: {
      'entryId': const AiParam.string('Entry ID from get_recent_revenue'),
      'amount': const AiParam.number(
        'New amount in rupees',
        required: false,
        min: 0,
      ),
      'description': const AiParam.string('New description', required: false),
      'payer': const AiParam.string('Who paid', required: false),
      'paymentMode': AiParam.enumOf(
        _payModes,
        'How it was paid',
        required: false,
      ),
      'date': const AiParam.date('Date received', required: false),
    },
    confirmText: (a) =>
        'Change revenue entry ${_str(a, 'entryId') ?? ''}'
        '${a['amount'] != null ? ' to ₹${a['amount']}' : ''}'
        '${_str(a, 'description') != null ? ' ("${_str(a, 'description')}")' : ''}?',
    run: (ctx, args) async {
      final id = _str(args, 'entryId');
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(revenueRepositoryProvider);
      final old = await repo.getRevenueEntry(id);
      if (old == null || old.isDeleted) {
        return AiToolResult.error('No revenue entry with id $id.');
      }
      final data = <String, dynamic>{};
      final back = <String, dynamic>{};
      final amount = _num(args, 'amount')?.toDouble();
      if (amount != null) {
        if (amount <= 0) return AiToolResult.error('Amount must be above 0.');
        data['amount'] = amount;
        back['amount'] = old.amount;
      }
      final desc = _str(args, 'description');
      if (desc != null) {
        data['description'] = desc;
        back['description'] = old.description;
      }
      final payer = _str(args, 'payer');
      if (payer != null) {
        data['payer'] = payer;
        back['payer'] = old.payer;
      }
      final mode = _str(args, 'paymentMode');
      if (mode != null) {
        if (!_payModes.contains(mode)) {
          return AiToolResult.error('Unknown payment mode $mode.');
        }
        data['paymentMode'] = mode;
        back['paymentMode'] = old.paymentMode;
      }
      final date = _date(args, 'date');
      if (date != null) {
        data['date'] = date;
        back['date'] = old.date;
      }
      if (data.isEmpty) return AiToolResult.error('Nothing to change.');
      try {
        await repo.updateRevenueEntry(id, data);
      } catch (e) {
        return AiToolResult.error("Couldn't update the entry: $e");
      }
      return AiToolResult.ok(
        {'entryId': id, 'changed': data.keys.toList()},
        summary: 'Updated revenue entry',
        undo: () => repo.updateRevenueEntry(id, back),
      );
    },
  ),
  AiTool(
    name: 'delete_revenue_entry',
    description:
        'Remove a revenue entry recorded by mistake. It is hidden from totals '
        'but kept in history. Get entryId from get_recent_revenue.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.revenue,
    params: const {
      'entryId': AiParam.string('Entry ID from get_recent_revenue'),
      'description': AiParam.string(
        'What the entry is, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Delete revenue entry ${_str(a, 'description') ?? _str(a, 'entryId') ?? ''}?',
    run: (ctx, args) async {
      final id = _str(args, 'entryId');
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(revenueRepositoryProvider);
      final old = await repo.getRevenueEntry(id);
      if (old == null || old.isDeleted) {
        return AiToolResult.error('No revenue entry with id $id.');
      }
      try {
        await repo.softDeleteRevenueEntry(id);
      } catch (e) {
        return AiToolResult.error("Couldn't delete the entry: $e");
      }
      return AiToolResult.ok({
        'entryId': id,
      }, summary: 'Deleted revenue entry "${old.description}"');
    },
  ),
  AiTool(
    name: 'set_invoice_status',
    description:
        'Set an invoice to paid, pending or overdue. This only changes the '
        'label; to take a payment use record_invoice_payment and to cancel '
        'use cancel_invoice.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.write,
    permission: ClinicPermission.billing,
    params: {
      'invoiceId': const AiParam.string('Invoice ID'),
      'status': AiParam.enumOf(['paid', 'pending', 'overdue'], 'New status'),
    },
    run: (ctx, args) async {
      final id = _str(args, 'invoiceId');
      final status = _str(args, 'status');
      if (id == null || status == null) {
        return AiToolResult.error('invoiceId and status are required.');
      }
      final label = switch (status) {
        'paid' => 'Paid',
        'pending' => 'Pending',
        'overdue' => 'Overdue',
        _ => null,
      };
      if (label == null) return AiToolResult.error('Unknown status $status.');
      final all = await ctx.read(invoicesStreamProvider.future);
      final inv = all.where((i) => i.id == id).firstOrNull;
      if (inv == null) return AiToolResult.error('No invoice with id $id.');
      if (inv.isCancelled) {
        return AiToolResult.error('That invoice is cancelled.');
      }
      final repo = InvoiceRepository();
      final was = inv.status;
      try {
        await repo.updateInvoiceStatus(id, label);
      } catch (e) {
        return AiToolResult.error("Couldn't change the status: $e");
      }
      return AiToolResult.ok(
        {'invoiceId': id, 'status': status, 'previousStatus': was},
        summary: 'Invoice ${inv.invoiceNumber} marked $status',
        undo: () => repo.updateInvoiceStatus(id, was),
      );
    },
  ),
  AiTool(
    name: 'delete_invoice',
    description:
        'Permanently delete an invoice. Cannot be undone. To keep a record '
        'use cancel_invoice instead.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.billing,
    params: const {
      'invoiceId': AiParam.string('Invoice ID'),
      'number': AiParam.string(
        'Invoice number, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Permanently delete invoice ${_str(a, 'number') ?? _str(a, 'invoiceId') ?? ''}? '
        'This cannot be undone.',
    run: (ctx, args) async {
      final id = _str(args, 'invoiceId');
      if (id == null) return AiToolResult.error('invoiceId is required.');
      final all = await ctx.read(invoicesStreamProvider.future);
      final inv = all.where((i) => i.id == id).firstOrNull;
      if (inv == null) return AiToolResult.error('No invoice with id $id.');
      try {
        await InvoiceRepository().deleteInvoice(id);
      } catch (e) {
        return AiToolResult.error("Couldn't delete the invoice: $e");
      }
      return AiToolResult.ok({
        'invoiceId': id,
      }, summary: 'Deleted invoice ${inv.invoiceNumber}');
    },
  ),

  // -------------------------------------------------------------- inventory
  AiTool(
    name: 'update_stock_item',
    description:
        'Change details of an inventory item: name, category, unit, reorder '
        'level, expiry, price per unit, supplier or batch. Send only the '
        'fields to change. To change the quantity use record_stock_movement.',
    group: AiToolGroup.inventory,
    risk: AiToolRisk.write,
    permission: ClinicPermission.inventory,
    params: const {
      'itemId': AiParam.string('Item ID from find_stock_item'),
      'name': AiParam.string('New name', required: false),
      'category': AiParam.string('Category', required: false),
      'unit': AiParam.string('Unit, e.g. box, strip', required: false),
      'minQuantity': AiParam.integer('Reorder level', required: false, min: 0),
      'expiry': AiParam.date('Expiry date', required: false),
      'price': AiParam.number(
        'Price per unit in rupees',
        required: false,
        min: 0,
      ),
      'supplier': AiParam.string('Supplier name', required: false),
      'batch': AiParam.string('Batch number', required: false),
    },
    run: (ctx, args) async {
      final id = _str(args, 'itemId');
      if (id == null) return AiToolResult.error('itemId is required.');
      final all = await ctx.read(medicinesStreamProvider.future);
      final old = all.where((m) => m.id == id && m.isActive).firstOrNull;
      if (old == null) return AiToolResult.error('No item with id $id.');
      final data = <String, dynamic>{};
      final back = <String, dynamic>{};
      void set(String key, Object? value, Object? was) {
        data[key] = value;
        back[key] = was;
      }

      final name = _str(args, 'name');
      if (name != null) set('name', name, old.name);
      final category = _str(args, 'category');
      if (category != null) set('category', category, old.category);
      final unit = _str(args, 'unit');
      if (unit != null) set('unit', unit, old.unit);
      final minQ = _num(args, 'minQuantity')?.round();
      if (minQ != null) {
        if (minQ < 0) {
          return AiToolResult.error('Reorder level cannot be negative.');
        }
        set('reorderThreshold', minQ, old.reorderThreshold);
      }
      if (_str(args, 'expiry') != null) {
        final d = _date(args, 'expiry');
        if (d == null) return AiToolResult.error('expiry must be YYYY-MM-DD.');
        set('expiryDate', d, old.expiryDate);
      }
      final price = _num(args, 'price')?.toDouble();
      if (price != null) {
        if (price < 0) return AiToolResult.error('Price cannot be negative.');
        set('unitPrice', price, old.unitPrice);
      }
      final supplier = _str(args, 'supplier');
      if (supplier != null) set('supplierName', supplier, old.supplierName);
      final batch = _str(args, 'batch');
      if (batch != null) set('batchNumber', batch, old.batchNumber);
      if (data.isEmpty) return AiToolResult.error('Nothing to change.');
      final repo = ctx.read(inventoryRepositoryProvider);
      try {
        await repo.updateMedicine(id, data);
      } catch (e) {
        return AiToolResult.error("Couldn't update the item: $e");
      }
      return AiToolResult.ok(
        {'itemId': id, 'changed': data.keys.toList()},
        summary: 'Updated ${name ?? old.name}',
        undo: () => repo.updateMedicine(id, back),
      );
    },
  ),
  AiTool(
    name: 'delete_stock_item',
    description:
        'Remove an inventory item from the list. Its past stock history is '
        'kept. Use find_stock_item for the itemId.',
    group: AiToolGroup.inventory,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.inventory,
    params: const {
      'itemId': AiParam.string('Item ID from find_stock_item'),
      'name': AiParam.string(
        'Item name, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Delete stock item ${_str(a, 'name') ?? _str(a, 'itemId') ?? ''}?',
    run: (ctx, args) async {
      final id = _str(args, 'itemId');
      if (id == null) return AiToolResult.error('itemId is required.');
      final all = await ctx.read(medicinesStreamProvider.future);
      final old = all.where((m) => m.id == id && m.isActive).firstOrNull;
      if (old == null) return AiToolResult.error('No item with id $id.');
      try {
        await ctx.read(inventoryRepositoryProvider).deleteMedicine(id);
      } catch (e) {
        return AiToolResult.error("Couldn't delete the item: $e");
      }
      return AiToolResult.ok({'itemId': id}, summary: 'Deleted ${old.name}');
    },
  ),

  // -------------------------------------------------------------- campaigns
  AiTool(
    name: 'update_campaign',
    description:
        'Change the title or message of a campaign that has not been sent '
        '(draft or scheduled). Use the id from list_campaigns.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.write,
    permission: ClinicPermission.messaging,
    params: const {
      'campaignId': AiParam.string('Campaign id'),
      'title': AiParam.string('New title', required: false),
      'message': AiParam.string('New message text', required: false),
    },
    run: (ctx, args) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return AiToolResult.error('Sign in first.');
      final id = _str(args, 'campaignId');
      if (id == null) return AiToolResult.error('campaignId is required.');
      final title = _str(args, 'title');
      final message = _str(args, 'message');
      if (title == null && message == null) {
        return AiToolResult.error('Nothing to change.');
      }
      final repo = ctx.read(campaignRepositoryProvider);
      final old = await repo.getCampaign(uid, id);
      if (old == null) return AiToolResult.error('No campaign with that id.');
      final s = old.status.name;
      if (s != 'draft' && s != 'scheduled') {
        return AiToolResult.error('That campaign has already been sent.');
      }
      try {
        await repo.updateCampaign(
          old.copyWith(
            title: title,
            message: message,
            updatedAt: DateTime.now(),
          ),
        );
      } catch (e) {
        return AiToolResult.error("Couldn't update the campaign: $e");
      }
      return AiToolResult.ok(
        {'campaignId': id, 'title': title ?? old.title},
        summary: 'Updated "${title ?? old.title}"',
        undo: () => repo.updateCampaign(old),
      );
    },
  ),
  AiTool(
    name: 'get_campaign_stats',
    description:
        'How campaigns did: messages sent, failed and success rate. Give a '
        'campaignId for one campaign, or leave it out for all campaigns '
        'together.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.read,
    permission: ClinicPermission.messaging,
    params: const {
      'campaignId': AiParam.string('Campaign id', required: false),
    },
    run: (ctx, args) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return AiToolResult.error('Sign in first.');
      final repo = ctx.read(campaignRepositoryProvider);
      final id = _str(args, 'campaignId');
      if (id == null) {
        final s = await repo.getAggregateStats(uid);
        return AiToolResult.ok({
          for (final e in s.entries)
            e.key: e.value is double
                ? (e.value as double).roundToDouble()
                : e.value,
        });
      }
      final c = await repo.getCampaign(uid, id);
      if (c == null) return AiToolResult.error('No campaign with that id.');
      return AiToolResult.ok({
        'campaignId': c.id,
        'title': c.title,
        'status': c.status.name,
        'recipients': c.totalRecipients,
        'emailsSent': c.emailsSent,
        'emailsFailed': c.emailsFailed,
        'whatsAppSent': c.whatsAppSent,
        'whatsAppFailed': c.whatsAppFailed,
        'successRatePercent': c.successRate.round(),
      });
    },
  ),

  // ----------------------------------------------------------------- dental
  AiTool(
    name: 'save_procedure_catalog_item',
    description:
        'Add a procedure to the clinic\'s dental catalog, or change one. Give '
        'procedureId (from list_procedure_catalog) to change; leave it out to '
        'add a new one, which needs a name. Send only the fields to change.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'procedureId': AiParam.string('Existing procedure ID', required: false),
      'name': AiParam.string('Procedure name', required: false),
      'code': AiParam.string('Short code', required: false),
      'category': AiParam.string('Category, e.g. endo', required: false),
      'defaultFee': AiParam.number(
        'Default fee in rupees',
        required: false,
        min: 0,
      ),
      'durationMinutes': AiParam.integer(
        'Usual duration in minutes',
        required: false,
        min: 1,
      ),
      'needsTooth': AiParam.boolean(
        'True if a tooth must be picked when logging it',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final repo = ctx.read(dentalRepositoryProvider);
      final doctorId = ctx.read(dentalDoctorIdProvider);
      final id = _str(args, 'procedureId');
      final name = _str(args, 'name');
      final code = _str(args, 'code');
      final category = _str(args, 'category');
      final fee = _num(args, 'defaultFee')?.toDouble();
      final mins = _num(args, 'durationMinutes')?.round();
      final needs = args['needsTooth'];
      if (id != null) {
        final all = await repo.getProcedureCatalog(
          doctorId,
          includeArchived: true,
        );
        final old = all.where((c) => c.id == id).firstOrNull;
        if (old == null) return AiToolResult.error('No such procedure');
        if (name == null &&
            code == null &&
            category == null &&
            fee == null &&
            mins == null &&
            needs is! bool) {
          return AiToolResult.error('Nothing to change.');
        }
        await repo.saveCatalogItem(
          old.copyWith(
            name: name,
            code: code,
            category: category,
            defaultPrice: fee,
            defaultDurationMinutes: mins,
            requiresToothSelection: needs is bool ? needs : null,
            updatedAt: DateTime.now(),
            syncStatus: 'pending',
          ),
        );
        return AiToolResult.ok(
          {'procedureId': id, 'name': name ?? old.name},
          summary: 'Updated ${name ?? old.name}',
          undo: () => repo.saveCatalogItem(old.copyWith(syncStatus: 'pending')),
        );
      }
      if (name == null) {
        return AiToolResult.error('A new procedure needs a name.');
      }
      final all = await repo.getProcedureCatalog(
        doctorId,
        includeArchived: true,
      );
      final dup = all
          .where((c) => c.name.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      if (dup != null) {
        return AiToolResult.error(
          '${dup.name} is already in the catalog (procedureId ${dup.id}).',
        );
      }
      final now = DateTime.now();
      final newId = 'cat_${now.microsecondsSinceEpoch}';
      await repo.saveCatalogItem(
        DentalProcedureCatalogModel(
          id: newId,
          doctorId: doctorId,
          code: code ?? name.toUpperCase().replaceAll(RegExp(r'\s+'), '_'),
          name: name,
          category: category ?? 'general',
          defaultPrice: fee,
          defaultDurationMinutes: mins,
          requiresToothSelection: needs is bool ? needs : true,
          createdAt: now,
          updatedAt: now,
          syncStatus: 'pending',
        ),
      );
      return AiToolResult.ok(
        {'procedureId': newId, 'name': name},
        summary: 'Added $name to the catalog',
        undo: () => repo.deleteCatalogItems([newId]),
      );
    },
  ),
  AiTool(
    name: 'archive_procedure',
    description:
        'Hide a procedure from the dental catalog (it stays on past records). '
        'Use list_procedure_catalog for the procedureId.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'procedureId': AiParam.string('Procedure ID from list_procedure_catalog'),
    },
    run: (ctx, args) async {
      final id = _str(args, 'procedureId');
      if (id == null) return AiToolResult.error('procedureId is required.');
      final repo = ctx.read(dentalRepositoryProvider);
      final all = await repo.getProcedureCatalog(
        ctx.read(dentalDoctorIdProvider),
      );
      final c = all.where((x) => x.id == id).firstOrNull;
      if (c == null) return AiToolResult.error('No such active procedure');
      await repo.archiveCatalogItem(id);
      return AiToolResult.ok(
        {'procedureId': id},
        summary: 'Archived ${c.name}',
        undo: () => repo.restoreCatalogItem(id),
      );
    },
  ),
  AiTool(
    name: 'delete_procedure_log',
    description:
        'Remove a procedure that was logged by mistake from a patient\'s '
        'procedure history. Needs the logId from the patient\'s procedure '
        'history and the patientId.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'patientId': AiParam.string('Patient ID'),
      'logId': AiParam.string('Procedure log ID'),
    },
    confirmText: (a) =>
        'Delete this logged procedure from the patient\'s history?',
    run: (ctx, args) async {
      final pid = _str(args, 'patientId');
      final id = _str(args, 'logId');
      if (pid == null || id == null) {
        return AiToolResult.error('patientId and logId are required.');
      }
      final repo = ctx.read(dentalRepositoryProvider);
      final logs = await repo.getProcedureLogsForPatient(pid);
      final log = logs.where((l) => l.id == id).firstOrNull;
      if (log == null) return AiToolResult.error('No such procedure log');
      await repo.deleteProcedureLog(id);
      ctx.refresh(patientProcedureLogProvider(pid));
      return AiToolResult.ok({
        'logId': id,
      }, summary: 'Deleted logged ${log.procedureName}');
    },
  ),
  AiTool(
    name: 'delete_treatment_plan_item',
    description:
        'Remove one item from a patient\'s treatment plan. Items already '
        'invoiced cannot be removed. Take itemId from get_treatment_plan.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'itemId': AiParam.string('Plan item ID from get_treatment_plan'),
    },
    confirmText: (a) => 'Remove this item from the treatment plan?',
    run: (ctx, args) async {
      final id = _str(args, 'itemId');
      if (id == null) return AiToolResult.error('itemId is required.');
      final repo = ctx.read(dentalRepositoryProvider);
      final all = await repo.getAllTreatmentPlanLineItems(
        ctx.read(dentalDoctorIdProvider),
      );
      final item = all.where((i) => i.id == id).firstOrNull;
      if (item == null) return AiToolResult.error('No such plan item');
      if (item.status == TreatmentPlanItemStatus.invoiced.code) {
        return AiToolResult.error('That item is already invoiced');
      }
      await repo.deleteTreatmentPlanLineItem(id);
      ctx.refresh(patientTreatmentPlanProvider(item.patientId));
      ctx.refresh(clinicTreatmentPlansProvider);
      return AiToolResult.ok({
        'itemId': id,
      }, summary: 'Removed ${item.procedureName} from the plan');
    },
  ),
  AiTool(
    name: 'update_lab_case_status',
    description:
        'Move a dental lab case to a new stage (sent, design, milling, qc, '
        'shipped, received, fitted, remake). Use the labCaseId from '
        'list_lab_cases.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: {
      'labCaseId': const AiParam.string('Lab case ID from list_lab_cases'),
      'stage': AiParam.enumOf([
        for (final s in LabCaseStage.values) s.name,
      ], 'New stage'),
      'note': const AiParam.string('Note for the history', required: false),
    },
    run: (ctx, args) async {
      final id = _str(args, 'labCaseId');
      final stageName = _str(args, 'stage');
      if (id == null || stageName == null) {
        return AiToolResult.error('labCaseId and stage are required.');
      }
      final stage = LabCaseStage.values
          .where((s) => s.name == stageName)
          .firstOrNull;
      if (stage == null) return AiToolResult.error('Unknown stage $stageName.');
      final repo = ctx.read(dentalRecordsRepoProvider);
      final rec = await repo.byId(id);
      if (rec == null || rec.kind != RecKind.labCase) {
        return AiToolResult.error('No lab case with id $id.');
      }
      final history = [...(rec.data['history'] as List? ?? const [])];
      history.add({
        'stage': stage.name,
        'at': DateTime.now().millisecondsSinceEpoch,
        'note': _str(args, 'note') ?? '',
      });
      final doctorId = ctx.read(dentalDoctorIdProvider);
      await repo.save(
        doctorId,
        rec.copyWith(
          data: {...rec.data, 'stage': stage.name, 'history': history},
        ),
      );
      return AiToolResult.ok(
        {'labCaseId': id, 'stage': stage.name},
        summary: 'Lab case moved to ${stage.label}',
        undo: () => repo.save(doctorId, rec),
      );
    },
  ),

  // -------------------------------------------------------------- homeopathy
  AiTool(
    name: 'update_case_sheet',
    description:
        'Add to or change a patient\'s homeopathy case sheet: chief problem, '
        'reason for consulting, the chief complaint details and extra notes. '
        'Send only the fields to change; the rest of the sheet is kept.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'patientId': AiParam.string('Patient ID from find_patient'),
      'chiefProblem': AiParam.string('Chief problem', required: false),
      'consultationReason': AiParam.string(
        'Reason for consulting',
        required: false,
      ),
      'complaint': AiParam.string('Chief complaint', required: false),
      'location': AiParam.string('Where it is felt', required: false),
      'sensation': AiParam.string('Sensation description', required: false),
      'onset': AiParam.string('When it began', required: false),
      'duration': AiParam.string('How long', required: false),
      'frequency': AiParam.string('How often', required: false),
      'progression': AiParam.string('How it has progressed', required: false),
      'triggers': AiParam.string('Triggering causes', required: false),
      'associatedSymptoms': AiParam.string(
        'Associated symptoms',
        required: false,
      ),
      'additionalNotes': AiParam.string('Extra notes', required: false),
    },
    run: (ctx, args) async {
      final pid = _str(args, 'patientId');
      if (pid == null) return AiToolResult.error('patientId is required.');
      const keys = [
        'chiefProblem',
        'consultationReason',
        'complaint',
        'location',
        'sensation',
        'onset',
        'duration',
        'frequency',
        'progression',
        'triggers',
        'associatedSymptoms',
        'additionalNotes',
      ];
      final changed = [
        for (final k in keys)
          if (_str(args, k) != null) k,
      ];
      if (changed.isEmpty) return AiToolResult.error('Nothing to change.');
      final repo = ctx.read(homeopathyRepositoryProvider);
      final old = await repo.getCaseSheetForPatient(pid);
      final base =
          old ??
          HomeopathyCaseSheet.empty(
            id: '',
            patientId: pid,
            doctorId: ctx.read(dentalDoctorIdProvider),
          );
      final next = base.copyWith(
        overview: base.overview.copyWith(
          chiefProblem: _str(args, 'chiefProblem'),
          consultationReason: _str(args, 'consultationReason'),
        ),
        chiefComplaint: base.chiefComplaint.copyWith(
          complaint: _str(args, 'complaint'),
          location: _str(args, 'location'),
          sensationDescription: _str(args, 'sensation'),
          onset: _str(args, 'onset'),
          duration: _str(args, 'duration'),
          frequency: _str(args, 'frequency'),
          progression: _str(args, 'progression'),
          triggeringCauses: _str(args, 'triggers'),
          associatedSymptoms: _str(args, 'associatedSymptoms'),
        ),
        additionalNotes: _str(args, 'additionalNotes'),
      );
      try {
        await repo.saveCaseSheet(next);
      } catch (e) {
        return AiToolResult.error("Couldn't save the case sheet: $e");
      }
      ctx.refresh(homeopathyCaseSheetProvider(pid));
      return AiToolResult.ok(
        {'patientId': pid, 'changed': changed, 'newSheet': old == null},
        summary: 'Updated the case sheet',
        undo: old == null
            ? null
            : () async {
                await repo.saveCaseSheet(old);
                ctx.refresh(homeopathyCaseSheetProvider(pid));
              },
      );
    },
  ),

  // ---------------------------------------------------------------- settings
  AiTool(
    name: 'set_low_end_mode',
    description:
        'Turn Low-end mode (fewer animations, less memory) on or off on this '
        'phone, or set it back to automatic.',
    group: AiToolGroup.core,
    risk: AiToolRisk.write,
    params: {
      'mode': AiParam.enumOf(['on', 'off', 'auto'], 'on, off, or auto'),
    },
    run: (ctx, args) async {
      final m = _str(args, 'mode');
      if (m != 'on' && m != 'off' && m != 'auto') {
        return AiToolResult.error('mode must be on, off or auto.');
      }
      final was = LowEndMode.mode.value;
      await LowEndMode.setMode(m == 'auto' ? null : m);
      return AiToolResult.ok(
        {'mode': m, 'effectivelyOn': LowEndMode.enabled.value},
        summary: 'Low-end mode set to $m',
        undo: () => LowEndMode.setMode(was),
      );
    },
  ),

  // ------------------------------------------------------------------ hours
  AiTool(
    name: 'remove_doctor_leave',
    description:
        'Remove a doctor\'s leave that starts on the given date. Use '
        'get_working_hours to see leave; leave doctorId out for the clinic '
        'owner.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {
      'from': AiParam.string('Leave start, ISO date or date-time.'),
      'doctorId': AiParam.string(
        'Doctor id from list_doctors.',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final from = DateTime.tryParse('${args['from'] ?? ''}');
      if (from == null) return AiToolResult.error('Give the leave start.');
      final hours = ctx.read(workingHoursProvider);
      if (hours == null) return AiToolResult.error('Hours are still loading.');
      final raw = args['doctorId'];
      final doctor = advisorDoctorUid(raw is String ? raw.trim() : '');
      bool same(DateTime a, DateTime b) =>
          a.year == b.year && a.month == b.month && a.day == b.day;
      final hit = hours.away
          .where((a) => a.doctorUid == doctor && same(a.from, from))
          .toList();
      if (hit.isEmpty) {
        return AiToolResult.error('No leave starting on that date.');
      }
      final repo = WorkingHoursRepository.instance;
      await repo.save(
        hours.copyWith(
          away: [
            for (final a in hours.away)
              if (!hit.contains(a)) a,
          ],
        ),
      );
      ctx.refresh(savedHoursProvider);
      return AiToolResult.ok(
        {'removed': hit.length},
        summary: 'Removed leave',
        undo: () async {
          await repo.save(hours);
          ctx.refresh(savedHoursProvider);
        },
      );
    },
  ),
];
