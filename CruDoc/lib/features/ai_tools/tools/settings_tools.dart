import 'package:firebase_auth/firebase_auth.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/services/local_storage_manager.dart';
import 'package:doctor_management_app/features/messaging/data/providers/reminder_settings_providers.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

const _mb = 1024 * 1024;

/// Clinic settings the person can change in Settings and Campaigns.
List<AiTool> settingsTools() => [
  AiTool(
    name: 'get_reminder_settings',
    description:
        'How automatic WhatsApp reminders and recalls are set: on or off and '
        'the channel order (WhatsApp, email).',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.read,
    permission: ClinicPermission.messaging,
    run: (ctx, args) async => AiToolResult.ok({
      'planIncludesMessaging': ctx.read(whatsAppRemindersAvailableProvider),
      'remindersOn': ctx.read(whatsAppRemindersEnabledProvider),
      'recallsOn': ctx.read(recallsEnabledProvider),
      'channelOrder': [
        for (final c in ctx.read(reminderChannelOrderProvider)) c.name,
      ],
    }),
  ),
  AiTool(
    name: 'set_whatsapp_reminders',
    description:
        'Turn the automatic evening-before WhatsApp appointment reminder on '
        'or off for the whole clinic.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.write,
    permission: ClinicPermission.messaging,
    params: const {'enabled': AiParam.boolean('True for on.')},
    run: (ctx, args) async {
      final on = args['enabled'];
      if (on is! bool) {
        return AiToolResult.error('enabled must be true or false.');
      }
      final was = ctx.read(whatsAppRemindersEnabledProvider);
      await setWhatsAppRemindersEnabled(on);
      return AiToolResult.ok(
        {'remindersOn': on},
        summary: on ? 'Reminders turned on' : 'Reminders turned off',
        undo: () => setWhatsAppRemindersEnabled(was),
      );
    },
  ),
  AiTool(
    name: 'set_recalls_enabled',
    description:
        'Turn automatic recall messages (time for your next visit) on or off.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.write,
    permission: ClinicPermission.messaging,
    params: const {'enabled': AiParam.boolean('True for on.')},
    run: (ctx, args) async {
      final on = args['enabled'];
      if (on is! bool) {
        return AiToolResult.error('enabled must be true or false.');
      }
      final was = ctx.read(recallsEnabledProvider);
      await setRecallsEnabled(on);
      return AiToolResult.ok(
        {'recallsOn': on},
        summary: on ? 'Recalls turned on' : 'Recalls turned off',
        undo: () => setRecallsEnabled(was),
      );
    },
  ),
  AiTool(
    name: 'set_reminder_channel_order',
    description: 'Choose which channel reminders try first: whatsapp or email.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.write,
    permission: ClinicPermission.messaging,
    params: {
      'first': AiParam.enumOf(['whatsapp', 'email'], 'Channel to try first.'),
    },
    run: (ctx, args) async {
      final first = ReminderChannel.values
          .where((c) => c.name == _str(args, 'first'))
          .firstOrNull;
      if (first == null) return AiToolResult.error('Pick whatsapp or email.');
      final was = ctx.read(reminderChannelOrderProvider);
      await setReminderChannelOrder([
        first,
        for (final c in ReminderChannel.values)
          if (c != first) c,
      ]);
      return AiToolResult.ok(
        {'first': first.name},
        summary: 'Reminders now try ${first.label} first',
        undo: () => setReminderChannelOrder(was),
      );
    },
  ),
  AiTool(
    name: 'get_storage_usage',
    description:
        'How much space CruDoc uses on this device, how much could be freed, '
        'and the storage limit (0 = none).',
    group: AiToolGroup.core,
    risk: AiToolRisk.read,
    run: (ctx, args) async {
      final r = await LocalStorageManager.instance.report();
      int m(int b) => (b / _mb).round();
      return AiToolResult.ok({
        'totalMb': m(r.totalBytes),
        'freeableCloudCopiesMb': m(r.cloudCopyBytes),
        'cacheMb': m(r.cacheBytes),
        'recordsMb': m(r.recordsBytes),
        'limitMb': m(r.limitBytes),
      });
    },
  ),
  AiTool(
    name: 'set_storage_limit',
    description:
        'Set the device storage limit in MB so old cloud-backed copies are '
        'removed above it. 0 means no limit. Records are never removed.',
    group: AiToolGroup.core,
    risk: AiToolRisk.confirm,
    confirmText: (a) => a['limitMb'] == 0
        ? 'Remove the storage limit?'
        : 'Set the device storage limit to ${a['limitMb']} MB? Cloud-backed '
              'copies above it will be removed from this device.',
    params: const {
      'limitMb': AiParam.integer('Limit in MB, 0 for none.', min: 0),
    },
    run: (ctx, args) async {
      final mb = (args['limitMb'] as num?)?.toInt();
      if (mb == null || mb < 0) {
        return AiToolResult.error('Give the limit in MB.');
      }
      final mgr = LocalStorageManager.instance;
      final was = await mgr.limitBytes();
      await mgr.setLimitBytes(mb * _mb);
      return AiToolResult.ok(
        {'limitMb': mb},
        summary: mb == 0
            ? 'Storage limit removed'
            : 'Storage limit set to $mb MB',
        undo: () => mgr.setLimitBytes(was),
      );
    },
  ),
  AiTool(
    name: 'get_letterhead',
    description:
        'The clinic details printed on documents: name, address, phone, '
        'email, website, timings, footer and terms.',
    group: AiToolGroup.core,
    risk: AiToolRisk.read,
    permission: ClinicPermission.settings,
    run: (ctx, args) async {
      final s = await ctx.read(clinicDocSettingsProvider.future);
      return AiToolResult.ok({
        'name': s.name,
        'tagline': s.tagline,
        'address': s.address,
        'phone': s.phone,
        'email': s.email,
        'website': s.website,
        'timings': s.timings,
        'regNo': s.regNo,
        'footerText': s.footerText,
        'termsText': s.termsText,
      });
    },
  ),
  AiTool(
    name: 'update_letterhead',
    description:
        'Change clinic details printed on documents. Send only the fields '
        'to change.',
    group: AiToolGroup.core,
    risk: AiToolRisk.write,
    permission: ClinicPermission.settings,
    params: const {
      'name': AiParam.string('Clinic name.', required: false),
      'tagline': AiParam.string('Tagline.', required: false),
      'address': AiParam.string('Address.', required: false),
      'phone': AiParam.string('Phone.', required: false),
      'email': AiParam.string('Email.', required: false),
      'website': AiParam.string('Website.', required: false),
      'timings': AiParam.string('Opening hours text.', required: false),
      'regNo': AiParam.string(
        'Clinic registration number printed on documents.',
        required: false,
      ),
      'footerText': AiParam.string('Footer line.', required: false),
      'termsText': AiParam.string('Terms text.', required: false),
    },
    run: (ctx, args) async {
      final old = await ctx.read(clinicDocSettingsProvider.future);
      final next = old.copyWith(
        name: _str(args, 'name'),
        tagline: _str(args, 'tagline'),
        address: _str(args, 'address'),
        phone: _str(args, 'phone'),
        email: _str(args, 'email'),
        website: _str(args, 'website'),
        timings: _str(args, 'timings'),
        regNo: _str(args, 'regNo'),
        footerText: _str(args, 'footerText'),
        termsText: _str(args, 'termsText'),
      );
      final changed = [
        for (final k in const [
          'name',
          'tagline',
          'address',
          'phone',
          'email',
          'website',
          'timings',
          'regNo',
          'footerText',
          'termsText',
        ])
          if (_str(args, k) != null) k,
      ];
      if (changed.isEmpty) return AiToolResult.error('Nothing to change.');
      final repo = DocRepository.instance;
      await repo.saveClinicSettings(next);
      return AiToolResult.ok(
        {'changed': changed},
        summary: 'Updated the letterhead',
        undo: () => repo.saveClinicSettings(old),
      );
    },
  ),
  AiTool(
    name: 'update_my_profile',
    description:
        'Change the signed-in doctor\'s own details printed on prescriptions '
        'and bills: qualification, specialty, registration number and '
        'council, phone, email. Send only the fields to change. The name '
        'cannot be changed here.',
    group: AiToolGroup.core,
    risk: AiToolRisk.write,
    params: const {
      'qualification': AiParam.string(
        'Qualifications, e.g. BDS, MDS.',
        required: false,
      ),
      'specialty': AiParam.string('Specialty.', required: false),
      'regNo': AiParam.string(
        'Medical council registration number.',
        required: false,
      ),
      'regCouncil': AiParam.string(
        'Registering council name.',
        required: false,
      ),
      'phone': AiParam.string('Phone shown on documents.', required: false),
      'email': AiParam.string('Email shown on documents.', required: false),
    },
    run: (ctx, args) async {
      const keys = [
        'qualification',
        'specialty',
        'regNo',
        'regCouncil',
        'phone',
        'email',
      ];
      final changed = [
        for (final k in keys)
          if (_str(args, k) != null) k,
      ];
      if (changed.isEmpty) return AiToolResult.error('Nothing to change.');
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return AiToolResult.error('Sign in first.');
      final old =
          await ctx.read(myDocProfileProvider.future) ??
          DoctorDocProfile(uid: uid);
      final next = old.copyWith(
        qualification: _str(args, 'qualification'),
        specialty: _str(args, 'specialty'),
        regNo: _str(args, 'regNo'),
        regCouncil: _str(args, 'regCouncil'),
        phone: _str(args, 'phone'),
        email: _str(args, 'email'),
      );
      final repo = DocRepository.instance;
      try {
        await repo.saveMyProfile(next);
      } catch (e) {
        return AiToolResult.error("Couldn't save the profile: $e");
      }
      return AiToolResult.ok(
        {'changed': changed},
        summary: 'Updated your document profile',
        undo: () => repo.saveMyProfile(old),
      );
    },
  ),
  AiTool(
    name: 'set_payment_fields',
    description:
        'Set the UPI id and bank details printed on bills and invoices '
        '(display only; this moves no money). Send only the fields to '
        'change.',
    group: AiToolGroup.core,
    risk: AiToolRisk.write,
    permission: ClinicPermission.settings,
    params: const {
      'upiId': AiParam.string('UPI id, e.g. clinic@upi.', required: false),
      'upiName': AiParam.string('Name shown with the UPI id.', required: false),
      'bankAccountName': AiParam.string(
        'Bank account holder name.',
        required: false,
      ),
      'bankAccountNumber': AiParam.string(
        'Bank account number.',
        required: false,
      ),
      'bankIfsc': AiParam.string('Bank IFSC code.', required: false),
      'bankName': AiParam.string('Bank name.', required: false),
    },
    run: (ctx, args) async {
      final old = await ctx.read(clinicDocSettingsProvider.future);
      final before = <String, String>{
        'upiId': old.upiId,
        'upiName': old.upiName,
        'bankAccountName': old.bankAccountName,
        'bankAccountNumber': old.bankAccountNumber,
        'bankIfsc': old.bankIfsc,
        'bankName': old.bankName,
      };
      final fields = <String, String>{
        for (final k in before.keys)
          if (_str(args, k) != null) k: _str(args, k)!,
      };
      if (fields.isEmpty) return AiToolResult.error('Nothing to change.');
      final repo = DocRepository.instance;
      await repo.savePaymentFields(fields);
      return AiToolResult.ok(
        {'changed': fields.keys.toList()},
        summary: 'Updated payment details on documents',
        undo: () => repo.savePaymentFields({
          for (final k in fields.keys) k: before[k]!,
        }),
      );
    },
  ),
];
