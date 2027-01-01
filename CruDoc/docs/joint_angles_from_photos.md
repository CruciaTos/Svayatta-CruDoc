# Joint angles from photos

On a region's range page, the camera under a movement measures it from a photo of the held position. A second photo, a quarter turn round, corrects for a limb that comes towards the camera.

**Off by default.** Firebase Remote Config `joint_photos` turns it on. To try it: `flutter run --dart-define=JOINT_PHOTOS=true`.

## What it measures

Shoulder flexion and abduction, elbow flexion, hip flexion and abduction, knee flexion. Turning movements, wrist, ankle, neck and back are still typed in: the body points do not show them.

## How

1. The body points are found on the device, by the posture check's finder. Any point can be dragged. Nothing is measured from a point that is only a guess.
2. One photo gives the angle between the limb and the trunk, or the limb above the joint, as it looks in the photo.
3. With a photo from the front and one from the side, the heights of the ear, shoulder and hip set the same scale for both. Each point then has a place in the room, and the angle is measured there. What is nearer a camera looks larger, and that is put right for a camera about 3 metres away.
4. If a joint is at different heights in the two photos, there is no angle: the patient moved, or a leg was taken for the other.

The photos are not kept. The degrees are saved with the number of photos (`lPhotos`, `rPhotos`), shown as "from photos", and marked with a star in the progress report. Under 10 degrees of change between such readings is "about the same".

## How far off it was

On computer-made pictures of one standing person in held positions, where the true angle is known, with the points as they were found and none put right by hand:

| | One photo | Two photos |
|---|---|---|
| Limb within 35 degrees of its plane, camera within 12 degrees of straight (168 readings) | 4.0 off on average, 98% within 10 | 3.8 off on average, 96% within 10 |
| Limb up to 50 degrees out of its plane, or camera up to 30 degrees off (44 readings) | 10.0 off on average, 59% within 10, worst 27 | 6.0 off on average, 82% within 10, worst 17 |

Where a point was hidden there was no reading, and the physio places it: 6 of the 168 with one photo, 14 with two (the ankle behind a bent knee).

So with a well placed camera and a limb in its plane, one photo is as good as two. The second one matters when either is not so.

Known weak spots: hip flexion reads 7 to 15 degrees low, because the finder pulls the raised knee towards the standing leg (drag it into place); a camera 30 degrees off from the side cannot be put right, so the page says so.

## Before it is switched on

**Not tried on a real person.** Follow part 2 of `camera_trial.md` with these photos: at least 20 volunteers, a physio and a goniometer, and go on only if 9 in 10 readings are within 10 degrees. `tool/joint_trial/` is a small app for that day: it takes the photos, asks for the goniometer's number and counts.

Google's heavier version of the body-point model was tried on the same pictures (1 January 2027): 4.6 and 3.9 degrees off in place of 4.0 and 3.8, at three times the size. Not worth it.
