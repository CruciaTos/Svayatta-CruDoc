import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

const _maxItems = 20;

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

Future<PatientFile?> _file(AiToolContext ctx, String? id) async {
  if (id == null) return null;
  final f = await FilesRepository.instance.file(id);
  return f == null || f.isDeleted ? null : f;
}

List<AiTool> fileAdminTools() => [
  AiTool(
    name: 'list_file_folders',
    description:
        'List the file folders the person can see (id, name, parent). Use '
        'to get a folderId for move_file or create_file_folder.',
    group: AiToolGroup.files,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    run: (ctx, args) async {
      final data = await ctx.read(filesDataProvider.future);
      final list = [
        for (final f in data.folders)
          if (!f.isDeleted) f,
      ];
      return AiToolResult.ok({
        'count': list.length,
        'folders': [
          for (final f in list.take(_maxItems))
            {
              'folderId': f.id,
              'name': f.name,
              if (f.parentId.isNotEmpty) 'parentId': f.parentId,
            },
        ],
        if (list.length > _maxItems) 'truncated': true,
      });
    },
  ),
  AiTool(
    name: 'create_file_folder',
    description:
        'Make a new folder in Files, at the top level or inside another '
        'folder. Starts private to the person.',
    group: AiToolGroup.files,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'name': AiParam.string('Folder name.'),
      'parentId': AiParam.string(
        'Parent folder id from list_file_folders. Leave out for top level.',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final name = _str(args, 'name');
      if (name == null) return AiToolResult.error('Give the folder a name.');
      final repo = FilesRepository.instance;
      try {
        final f = await repo.createFolder(
          name,
          parentId: _str(args, 'parentId') ?? '',
        );
        return AiToolResult.ok(
          {'folderId': f.id, 'name': f.name},
          summary: 'Created folder "${f.name}"',
          undo: () => repo.deleteFolder(f.id),
        );
      } on FilesException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'rename_file',
    description:
        'Rename a file (id from list_patient_files). Keeps the extension.',
    group: AiToolGroup.files,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fileId': AiParam.string('File id.'),
      'name': AiParam.string('New name.'),
    },
    run: (ctx, args) async {
      final f = await _file(ctx, _str(args, 'fileId'));
      final name = _str(args, 'name');
      if (f == null) return AiToolResult.error('No file with that id.');
      if (name == null) return AiToolResult.error('Give the file a name.');
      final repo = FilesRepository.instance;
      try {
        await repo.renameFile(f.id, name);
      } on FilesException catch (e) {
        return AiToolResult.error(e.message);
      }
      return AiToolResult.ok(
        {'fileId': f.id},
        summary: 'Renamed "${f.name}"',
        undo: () => repo.renameFile(f.id, f.name),
      );
    },
  ),
  AiTool(
    name: 'set_file_note',
    description:
        'Write or replace the short note on a file. An empty note clears it.',
    group: AiToolGroup.files,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fileId': AiParam.string('File id.'),
      'note': AiParam.string('The note text.'),
    },
    run: (ctx, args) async {
      final f = await _file(ctx, _str(args, 'fileId'));
      if (f == null) return AiToolResult.error('No file with that id.');
      final note = args['note'] is String ? args['note'] as String : '';
      final repo = FilesRepository.instance;
      await repo.setNote(f.id, note);
      return AiToolResult.ok(
        {'fileId': f.id},
        summary: 'Updated the note on "${f.name}"',
        undo: () => repo.setNote(f.id, f.note),
      );
    },
  ),
  AiTool(
    name: 'move_file',
    description:
        'Move a file into a folder (id from list_file_folders). Leave '
        'folderId out to take it out of any folder.',
    group: AiToolGroup.files,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fileId': AiParam.string('File id.'),
      'folderId': AiParam.string('Target folder id.', required: false),
    },
    run: (ctx, args) async {
      final f = await _file(ctx, _str(args, 'fileId'));
      if (f == null) return AiToolResult.error('No file with that id.');
      final repo = FilesRepository.instance;
      try {
        await repo.moveFiles([f.id], _str(args, 'folderId') ?? '');
      } on FilesException catch (e) {
        return AiToolResult.error(e.message);
      }
      return AiToolResult.ok(
        {'fileId': f.id},
        summary: 'Moved "${f.name}"',
        undo: () => repo.moveFiles([f.id], f.folderId),
      );
    },
  ),
  AiTool(
    name: 'attach_file_to_patient',
    description:
        'Assign a file to a patient (patient id from find_patient). Use for '
        'a scanned or received file that has no patient yet.',
    group: AiToolGroup.files,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fileId': AiParam.string('File id.'),
      'patientId': AiParam.string('Patient id from find_patient.'),
    },
    run: (ctx, args) async {
      final f = await _file(ctx, _str(args, 'fileId'));
      final pid = _str(args, 'patientId');
      if (f == null) return AiToolResult.error('No file with that id.');
      if (pid == null) return AiToolResult.error('A patient id is needed.');
      final repo = FilesRepository.instance;
      await repo.changePatient(f.id, pid);
      ctx.refresh(patientFilesProvider(pid));
      if (f.patientId.isNotEmpty) {
        ctx.refresh(patientFilesProvider(f.patientId));
      }
      return AiToolResult.ok(
        {'fileId': f.id, 'patientId': pid},
        summary: 'Attached "${f.name}" to the patient',
        undo: () async {
          if (f.patientId.isNotEmpty) {
            await repo.changePatient(f.id, f.patientId);
          }
        },
      );
    },
  ),
  AiTool(
    name: 'delete_file',
    description:
        'Delete a file for good: its stored copies are removed too. Cannot '
        'be undone.',
    group: AiToolGroup.files,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fileId': AiParam.string('File id.'),
      'fileName': AiParam.string(
        'File name, shown on the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Delete ${a['fileName'] ?? 'this file'}? This cannot be undone.',
    run: (ctx, args) async {
      final f = await _file(ctx, _str(args, 'fileId'));
      if (f == null) return AiToolResult.error('No file with that id.');
      await FilesRepository.instance.deleteFile(f.id);
      if (f.patientId.isNotEmpty) {
        ctx.refresh(patientFilesProvider(f.patientId));
      }
      return AiToolResult.ok({'fileId': f.id}, summary: 'Deleted "${f.name}"');
    },
  ),
];
