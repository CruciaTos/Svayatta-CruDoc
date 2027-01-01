import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dental/specialties/pedo/large_mode.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A sidebar page on its own, in a window on another monitor, with what the
/// shell gives it: the background and, for dentists, the larger text.
class ShellScreenPage extends ConsumerWidget {
  const ShellScreenPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget content = SizedBox.expand(child: child);
    if (ref.watch(isDentalProvider)) {
      final large = ref.watch(largeModeProvider).value ?? false;
      final scale = large ? largeModeScale : normalModeScale;
      final media = MediaQuery.of(context);
      content = MediaQuery(
        data: media.copyWith(
          textScaler: TextScaler.linear(media.textScaler.scale(1) * scale),
        ),
        child: CruIconScale(scale: scale, child: content),
      );
    }
    return Scaffold(
      backgroundColor: context.cru.canvas,
      body: Stack(
        children: [
          const Positioned.fill(child: MobileBackdrop()),
          SafeArea(child: content),
        ],
      ),
    );
  }
}
