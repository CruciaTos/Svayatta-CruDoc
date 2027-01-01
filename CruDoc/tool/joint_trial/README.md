# Trial of joint angles from photos

A small app for part 2 of `docs/camera_trial.md`: a physio, a goniometer and at least 20 volunteers. It uses the same measuring screen as CruDoc, and has no login, no clinic and no names.

```
flutter build apk --release -t tool/joint_trial/main.dart --target-platform android-arm64
```

It installs under CruDoc's own name on the phone, so **use a phone that does not have CruDoc on it.** A phone that has it refuses the trial app, and removing CruDoc first would lose what has not been synced.

The readings stay on that phone. "Copy the results" gives a table to paste into a spreadsheet. The photos are not kept.
