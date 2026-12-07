# CruDoc: patient photos

Working directory: the Flutter app `CruDoc/`.

## Goal
A doctor can set a patient's photo and it fills the phone profile poster (`PatientPosterHero(photo: ...)` in `lib/features/patients/presentation/widgets/details/poster_hero.dart`, already supports an `ImageProvider?` that nobody passes yet, from `patient_details_view.dart`). It must survive restart and show on the doctor's other devices.

## Storage decision
Reuse the existing patient files pipeline (`lib/features/files/data/`: `files_repository.dart`, `file_models.dart`, `files_cloud_sync.dart`, `file_previews.dart`, `files_providers.dart`). The photo is an ordinary patient file image marked as the profile photo by an EXISTING field (category / tag / note / kind) so that:
- no database migration, no new cloud path, no change to Firestore or Storage rules or Cloud Functions;
- whatever encryption and sync files already have applies to it.
Newest marked file wins. If no existing field can carry the marker without a schema or rules change, STOP and say what would be needed; do not invent a new storage path.

## Behaviour (phone)
- No photo: the poster stays blank, with one small round camera button in its top right corner.
- Tap the camera button (or, with a photo, tap the photo area): bottom sheet with "Take photo", "Choose from gallery", and "Remove photo" when there is one. Use `image_picker` (already a dependency) with maxWidth 1600 and imageQuality 85. Only for users with the patient edit permission already used by `canEdit` on that screen.
- Show the local image immediately after picking; a failure shows a short plain message.
- With a photo: BoxFit.cover, aligned slightly to the top so faces are not cut. Name tap and other field taps keep working.
- The profile photo must NOT appear in the Files lists or the Files count.
- Deleting or merging patients must treat it like any other file.
PC/tablet screens: no change, except that the photo file is hidden from their Files lists too. Avatars elsewhere stay grey monograms (project UI rule).

## Rules
Use design tokens (see `.claude/rules/crudoc-ui.md`). No new packages, no new tests, no network, no git commit/push/checkout/stash/reset. Do not touch `pubspec.lock`. Do not read `local/`, `.env` or secrets. If iOS `Info.plist` lacks camera or photo library usage strings, say so in the report.

## Verify and report
`dart analyze` on changed files, no errors or warnings. Report: how the photo is marked, how sync works for it, files changed, anything unsure. Short.
