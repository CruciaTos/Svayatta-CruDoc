import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/providers/storage_sync_providers.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart';

void main() {
  Future<List<AttentionItem>> attention({
    required List<PendingUpload> failed,
    required int pending,
  }) async {
    final container = ProviderContainer(
      // Everything else has no data here and is simply left out.
      retry: (_, _) => null,
      overrides: [
        failedUploadsProvider.overrideWith((ref) async => failed),
        pendingUploadCountProvider.overrideWith((ref) => Stream.value(pending)),
      ],
    );
    addTearDown(container.dispose);
    final feed = container.listen(activityFeedProvider, (_, _) {});
    await container.read(failedUploadsProvider.future);
    return [
      for (final a in feed.read().attention)
        if (a.kind == AttentionKind.failedUploads) a,
    ];
  }

  PendingUpload upload(String id) => PendingUpload(
    id: id,
    doctorId: 'd',
    kind: UploadKind.clinicalXray,
    localPath: 'x',
    contentType: 'image/jpeg',
    status: UploadStatus.failed,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  test('failed files need attention', () async {
    final items = await attention(
      failed: [upload('a'), upload('b')],
      pending: 0,
    );
    expect(items.single.title, '2 files failed to upload');
    expect(items.single.detail, 'X-ray');
  });

  test('waiting files do not', () async {
    expect(await attention(failed: const [], pending: 3), isEmpty);
  });
}
