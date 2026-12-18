import 'package:doctor_management_app/core/ui/cru_glass.dart';
import 'package:doctor_management_app/core/ui/ios_style.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Shows a date wheel on iPhone/iPad and Material [showDatePicker] elsewhere.
Future<DateTime?> pickDate(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String? helpText,
}) {
  if (!iosStyle) {
    return showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: helpText,
    );
  }

  final minDate = DateUtils.dateOnly(firstDate);
  final rawMax = DateUtils.dateOnly(lastDate);
  final maxDate = rawMax.isBefore(minDate) ? minDate : rawMax;
  var current = DateUtils.dateOnly(initialDate);
  if (current.isBefore(minDate)) current = minDate;
  if (current.isAfter(maxDate)) current = maxDate;

  return showCupertinoModalPopup<DateTime>(
    context: context,
    builder: (popupContext) => _CupertinoPickerPanel(
      helpText: helpText,
      onCancel: () => Navigator.pop(popupContext),
      onDone: () => Navigator.pop(popupContext, current),
      picker: CupertinoDatePicker(
        mode: CupertinoDatePickerMode.date,
        initialDateTime: current,
        minimumDate: minDate,
        maximumDate: maxDate,
        use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        onDateTimeChanged: (dt) => current = dt,
      ),
    ),
  );
}

/// Shows a time wheel on iPhone/iPad and Material [showTimePicker] elsewhere.
Future<TimeOfDay?> pickTime(
  BuildContext context, {
  required TimeOfDay initialTime,
  String? helpText,
}) {
  if (!iosStyle) {
    return showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: helpText,
    );
  }

  final now = DateTime.now();
  final initialDateTime = DateTime(
    now.year,
    now.month,
    now.day,
    initialTime.hour,
    initialTime.minute,
  );
  var current = initialTime;

  return showCupertinoModalPopup<TimeOfDay>(
    context: context,
    builder: (popupContext) => _CupertinoPickerPanel(
      helpText: helpText,
      onCancel: () => Navigator.pop(popupContext),
      onDone: () => Navigator.pop(popupContext, current),
      picker: CupertinoDatePicker(
        mode: CupertinoDatePickerMode.time,
        initialDateTime: initialDateTime,
        use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        onDateTimeChanged: (dt) =>
            current = TimeOfDay(hour: dt.hour, minute: dt.minute),
      ),
    ),
  );
}

class _CupertinoPickerPanel extends StatelessWidget {
  const _CupertinoPickerPanel({
    required this.helpText,
    required this.onCancel,
    required this.onDone,
    required this.picker,
  });

  final String? helpText;
  final VoidCallback onCancel;
  final VoidCallback onDone;
  final Widget picker;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruGlass(
      radius: const BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
      topHairline: true,
      fallbackColor: c.surface,
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CruSpace.s16,
                      vertical: CruSpace.s10,
                    ),
                    onPressed: onCancel,
                    child: Text('Cancel', style: CruType.text.tint(c.label2)),
                  ),
                  Expanded(
                    child: helpText == null
                        ? const SizedBox.shrink()
                        : Text(
                            helpText!,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.caption.tint(c.label2),
                          ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CruSpace.s16,
                      vertical: CruSpace.s10,
                    ),
                    onPressed: onDone,
                    child: Text(
                      'Done',
                      style: CruType.text.w600.tint(c.accentText),
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: 216,
                child: CupertinoTheme(
                  data: CupertinoThemeData(
                    brightness: c.isEvening
                        ? Brightness.dark
                        : Brightness.light,
                  ),
                  child: picker,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
