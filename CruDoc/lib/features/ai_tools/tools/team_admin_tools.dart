import 'package:doctor_management_app/core/clinic/clinic_invites.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_team_api.dart';
import 'package:doctor_management_app/core/people/crudoc_id.dart';
import 'package:doctor_management_app/features/team/data/team_providers.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

const _maxItems = 15;

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

Future<ClinicRole?> _role(AiToolContext ctx, String? roleId) async {
  if (roleId == null) return null;
  final roles = await ctx.read(clinicRolesProvider.future);
  for (final r in roles) {
    if (r.id == roleId) return r;
  }
  return null;
}

Future<ClinicMember?> _member(AiToolContext ctx, String? uid) async {
  if (uid == null) return null;
  final members = await ctx.read(clinicMembersProvider.future);
  for (final m in members) {
    if (m.uid == uid) return m;
  }
  return null;
}

List<AiTool> teamAdminTools() => [
  AiTool(
    name: 'list_roles',
    description:
        'List the clinic roles (id, name, doctor or staff). Use to get a '
        'roleId for inviting someone or changing their role.',
    group: AiToolGroup.team,
    risk: AiToolRisk.read,
    permission: ClinicPermission.team,
    run: (ctx, args) async {
      final roles = await ctx.read(clinicRolesProvider.future);
      return AiToolResult.ok({
        'roles': [
          for (final r in roles.take(_maxItems))
            {'roleId': r.id, 'name': r.name, 'kind': r.kind.value},
        ],
      });
    },
  ),
  AiTool(
    name: 'list_pending_invites',
    description:
        'List invitations to join the clinic that are still waiting to be '
        'accepted (name, role, phone, id).',
    group: AiToolGroup.team,
    risk: AiToolRisk.read,
    permission: ClinicPermission.team,
    run: (ctx, args) async {
      final invites = await ctx.read(clinicInvitesProvider.future);
      return AiToolResult.ok({
        'count': invites.length,
        'invites': [
          for (final i in invites.take(_maxItems))
            {
              'inviteId': i.id,
              'name': i.name,
              'role': i.roleName,
              'kind': i.kind.value,
              if (i.phone.isNotEmpty) 'phone': i.phone,
              if (i.expiresAt != null)
                'expires': i.expiresAt!.toIso8601String(),
            },
        ],
        if (invites.length > _maxItems) 'truncated': true,
      });
    },
  ),
  AiTool(
    name: 'invite_team_member',
    description:
        'Invite a person to join the clinic by mobile number. They get the '
        'invite when they open CruDoc. Get roleId from list_roles. A doctor '
        'needs a specialty.',
    group: AiToolGroup.team,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.team,
    params: const {
      'name': AiParam.string("The person's name."),
      'phone': AiParam.string(
        '10-digit Indian mobile number, or the full number starting with +.',
      ),
      'roleId': AiParam.string('Role id from list_roles.'),
      'kind': AiParam.enumOf(['doctor', 'staff'], 'Doctor or staff.'),
      'specialty': AiParam.string(
        "The doctor's specialty, for example Dentist or Physiotherapist.",
        required: false,
      ),
    },
    confirmText: (a) =>
        'Invite ${a['name'] ?? 'this person'} (${a['phone'] ?? ''}) to the '
        'clinic?',
    run: (ctx, args) async {
      final clinicId = ctx.access?.clinicId;
      if (clinicId == null) {
        return AiToolResult.error('The clinic is not loaded yet. Try again.');
      }
      final name = _str(args, 'name');
      final phone = invitePhoneE164(_str(args, 'phone') ?? '');
      if (name == null) return AiToolResult.error('Add a name.');
      if (phone == null) {
        return AiToolResult.error(
          'Enter a 10-digit mobile number, or the full number starting '
          'with +.',
        );
      }
      final role = await _role(ctx, _str(args, 'roleId'));
      if (role == null) {
        return AiToolResult.error('No role with that id. Use list_roles.');
      }
      final me = ctx.access;
      if (me != null && !canGiveRole(me, role)) {
        return AiToolResult.error('You cannot give that role.');
      }
      final kind = MemberKind.fromString(_str(args, 'kind'));
      final specialty = _str(args, 'specialty');
      if (kind == MemberKind.doctor && specialty == null) {
        return AiToolResult.error("Say the doctor's specialty.");
      }
      try {
        final result = await ClinicTeamApi.instance.invite(
          clinicId: clinicId,
          name: name,
          phone: phone,
          kind: kind,
          roleId: role.id,
          specialty: kind == MemberKind.doctor ? specialty : null,
        );
        ctx.refresh(clinicInvitesProvider);
        return AiToolResult.ok({
          'inviteId': result.inviteId,
          'onCruDoc': result.onCruDoc,
        }, summary: 'Invited $name as ${role.name}');
      } on ClinicTeamException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'cancel_invite',
    description:
        'Withdraw a pending invitation (id from list_pending_invites).',
    group: AiToolGroup.team,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.team,
    params: const {'inviteId': AiParam.string('Invite id.')},
    confirmText: (a) => 'Withdraw this invitation?',
    run: (ctx, args) async {
      final clinicId = ctx.access?.clinicId;
      final id = _str(args, 'inviteId');
      if (clinicId == null) {
        return AiToolResult.error('The clinic is not loaded yet. Try again.');
      }
      if (id == null) return AiToolResult.error('An invite id is needed.');
      try {
        await ClinicTeamApi.instance.cancelInvite(
          clinicId: clinicId,
          inviteId: id,
        );
        ctx.refresh(clinicInvitesProvider);
        return AiToolResult.ok({
          'inviteId': id,
        }, summary: 'Invitation withdrawn');
      } on ClinicTeamException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'change_member_role',
    description:
        "Change a team member's role. Get memberId from list_team_members "
        'and roleId from list_roles.',
    group: AiToolGroup.team,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.team,
    params: const {
      'memberId': AiParam.string('Member id from list_team_members.'),
      'roleId': AiParam.string('New role id from list_roles.'),
    },
    confirmText: (a) => 'Change this team member\'s role?',
    run: (ctx, args) async {
      final clinicId = ctx.access?.clinicId;
      if (clinicId == null) {
        return AiToolResult.error('The clinic is not loaded yet. Try again.');
      }
      final member = await _member(ctx, _str(args, 'memberId'));
      if (member == null) return AiToolResult.error('No such team member.');
      if (member.isOwner) {
        return AiToolResult.error("The owner's role cannot be changed.");
      }
      final role = await _role(ctx, _str(args, 'roleId'));
      if (role == null) {
        return AiToolResult.error('No role with that id. Use list_roles.');
      }
      final me = ctx.access;
      if (me != null && !canGiveRole(me, role)) {
        return AiToolResult.error('You cannot give that role.');
      }
      final oldRole = member.roleId;
      try {
        await ClinicTeamApi.instance.updateMember(
          clinicId: clinicId,
          uid: member.uid,
          roleId: role.id,
        );
      } on ClinicTeamException catch (e) {
        return AiToolResult.error(e.message);
      }
      ctx.refresh(clinicMembersProvider);
      return AiToolResult.ok(
        {'memberId': member.uid, 'role': role.name},
        summary: '${member.name} is now ${role.name}',
        undo: () async {
          await ClinicTeamApi.instance.updateMember(
            clinicId: clinicId,
            uid: member.uid,
            roleId: oldRole,
          );
          ctx.refresh(clinicMembersProvider);
        },
      );
    },
  ),
  AiTool(
    name: 'remove_team_member',
    description:
        'Remove a person from the clinic. They are signed out on every '
        'device. Cannot be undone from here.',
    group: AiToolGroup.team,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.team,
    params: const {
      'memberId': AiParam.string('Member id from list_team_members.'),
      'memberName': AiParam.string(
        'Their name, shown on the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Remove ${a['memberName'] ?? 'this person'} from the clinic? They '
        'will be signed out on every device.',
    run: (ctx, args) async {
      final clinicId = ctx.access?.clinicId;
      if (clinicId == null) {
        return AiToolResult.error('The clinic is not loaded yet. Try again.');
      }
      final member = await _member(ctx, _str(args, 'memberId'));
      if (member == null) return AiToolResult.error('No such team member.');
      if (member.isOwner) {
        return AiToolResult.error('The owner cannot be removed.');
      }
      if (member.uid == ctx.access?.uid) {
        return AiToolResult.error('You cannot remove yourself.');
      }
      try {
        await ClinicTeamApi.instance.removeMember(
          clinicId: clinicId,
          uid: member.uid,
        );
      } on ClinicTeamException catch (e) {
        return AiToolResult.error(e.message);
      }
      ctx.refresh(clinicMembersProvider);
      return AiToolResult.ok({
        'memberId': member.uid,
      }, summary: '${member.name} was removed');
    },
  ),
  AiTool(
    name: 'get_my_crudoc_id',
    description:
        "The signed-in person's own CruDoc ID (8 characters) that others can "
        'use to find them.',
    group: AiToolGroup.team,
    risk: AiToolRisk.read,
    run: (ctx, args) async {
      try {
        final id = await ctx.read(myCrudocIdProvider.future);
        return AiToolResult.ok({'crudocId': formatCrudocId(id)});
      } on CrudocIdException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'find_person_by_crudoc_id',
    description:
        'Find a doctor or staff member on CruDoc by their CruDoc ID, like '
        'K7Q9-2XMB. Returns their name, specialty and clinic.',
    group: AiToolGroup.team,
    risk: AiToolRisk.read,
    params: const {'crudocId': AiParam.string('The CruDoc ID.')},
    run: (ctx, args) async {
      final raw = _str(args, 'crudocId');
      if (raw == null || normalizeCrudocId(raw) == null) {
        return AiToolResult.error('That is not a valid CruDoc ID.');
      }
      try {
        final p = await CrudocIdApi.find(raw);
        return AiToolResult.ok({
          'uid': p.uid,
          'name': p.name,
          'crudocId': p.crudocId,
          'isDoctor': p.isDoctor,
          if (p.doctor.specialty.isNotEmpty) 'specialty': p.doctor.specialty,
          if (p.doctor.clinicName.isNotEmpty) 'clinic': p.doctor.clinicName,
          if (p.doctor.city.isNotEmpty) 'city': p.doctor.city,
        });
      } on CrudocIdException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
];
