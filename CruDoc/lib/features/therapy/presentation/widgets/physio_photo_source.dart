import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The path of a new photo, from the camera or from the device.
Future<String?> pickPhysioPhoto(BuildContext context) async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    final r = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      dialogTitle: 'Choose the photo',
    );
    return r?.files.firstOrNull?.path;
  }
  final source = await showPhysioForm<ImageSource>(
    context,
    const _SourceSheet(),
    tone: PhysioTone.body,
  );
  if (source == null) return null;
  return (await ImagePicker().pickImage(source: source))?.path;
}

class _SourceSheet extends StatelessWidget {
  const _SourceSheet();

  @override
  Widget build(BuildContext context) => PhysioFormSheet(
    title: 'Add photo',
    children: [
      CruButton(
        label: 'Take a photo',
        large: true,
        expand: true,
        onPressed: () => Navigator.of(context).pop(ImageSource.camera),
      ),
      const SizedBox(height: CruSpace.s12),
      CruButton(
        label: 'Choose from the phone',
        kind: CruButtonKind.secondary,
        large: true,
        expand: true,
        onPressed: () => Navigator.of(context).pop(ImageSource.gallery),
      ),
    ],
  );
}
