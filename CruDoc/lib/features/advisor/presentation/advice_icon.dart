import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What a suggestion is about, at a glance.
CruIconData adviceIcon(AdviceKind kind) => switch (kind) {
  AdviceKind.stockRunningOut || AdviceKind.labNotBack => CruIcons.box,
  AdviceKind.sterilisationNotLogged => CruIcons.flask,
  AdviceKind.paymentUnconfirmed ||
  AdviceKind.oldDues ||
  AdviceKind.duesOver30 ||
  AdviceKind.unbilled ||
  AdviceKind.collectionLow ||
  AdviceKind.expenseHigh ||
  AdviceKind.creditsLow ||
  AdviceKind.subscriptionExpiring => CruIcons.rupee,
  AdviceKind.invoicesUnpaid ||
  AdviceKind.notesUnfinished ||
  AdviceKind.consentMissing ||
  AdviceKind.findingNoPlan ||
  AdviceKind.documentsIncomplete => CruIcons.fileText,
  AdviceKind.freedSlot ||
  AdviceKind.requestsWaiting ||
  AdviceKind.quietDay ||
  AdviceKind.busyDay ||
  AdviceKind.followUpOverdue ||
  AdviceKind.treatmentNotBooked ||
  AdviceKind.openWorkToday ||
  AdviceKind.oftenMissedSlot => CruIcons.calendar,
  AdviceKind.staffTasksOverdue || AdviceKind.unclosed => CruIcons.check,
  AdviceKind.noPhone => CruIcons.phone,
  AdviceKind.homeRoute || AdviceKind.noTravelTime => CruIcons.home,
  AdviceKind.notSynced ||
  AdviceKind.storageFull ||
  AdviceKind.remindersOff => CruIcons.warning,
  AdviceKind.noShowRisk ||
  AdviceKind.repeatCanceller ||
  AdviceKind.oneDoctorOverloaded ||
  AdviceKind.stalledPackage ||
  AdviceKind.packageExpiring ||
  AdviceKind.packageUsedUp ||
  AdviceKind.treatmentStopped ||
  AdviceKind.homePainUp ||
  AdviceKind.homeExerciseStopped ||
  AdviceKind.painNotImproving ||
  AdviceKind.newNoReturn ||
  AdviceKind.notSeenIn6Months => CruIcons.user,
  AdviceKind.referralSilent => CruIcons.arrowUpRight,
  _ => CruIcons.clock,
};
