# Camera trial

Before any screen for measuring joints or counting home exercises is designed, a small trial decides whether a phone camera is good enough. If it fails, both stop, and the Done button and typed degrees stay as they are.

Nothing here is in the app or on the patient's page yet.

## Put the page up

In the `CruDoc` folder:

```
node care_web/build_trial.mjs
npx vercel deploy --yes --scope svayatta --cwd care_web/trial_dist
```

The first line fetches Google's body-point finder (about 6 MB) and checks it is the very file we chose. Open the address Vercel gives on each phone. A camera only opens on an `https` address, so opening the file by itself does not work.

The page shows its own rules to the browser: it may not contact any other address. The video is never saved or sent. Version 0.10.21 of the finder is used on purpose, because 1.5.0 reports usage to Google.

## Part 1: three phones

One mid-range Android, one low-cost Android and one iPhone. On each:

1. Open the camera. Write down how long the first load took and how many MB it was (the page shows both).
2. Run "Five minutes" with someone in view. Then feel the phone.
3. Copy the results and keep them.

| Question | Good enough |
|---|---|
| Pictures a second | 15 or more, in the fifth minute too |
| Heat | Not too hot to hold |
| First download | Loads on clinic Wi-Fi in under 20 seconds |
| Works at all | Chrome on both Androids and Safari on the iPhone |

Then open the same page inside the CruDoc app's web view on Android, iPhone and Windows. That needs a small test build, made only if the phones pass.

**If a phone fails, stop here.**

## Part 2: shoulder and knee, against a goniometer

1. At least 20 volunteers, a physio and a goniometer. Each volunteer is told what it is for and may say no.
2. For each: shoulder lift forward, shoulder lift to the side, and knee bend. Both ways of measuring, twice each.
3. The physio measures first and does not look at the phone. Type the goniometer's number after the phone has given its own.
4. The page counts how many are within 10 degrees.

**Go on only if at least 9 in 10 are.** Then the other joints and the timed tests can follow.

A reading the page refused is not a miss. Write down how often it refused: a page that refuses most people is no use either.

## Part 3: counting

Three exercises: shoulder raise, sit to stand, and seated knee straightening. Someone counts out loud while the page counts. It passes when it is right within 1 in 10 repetitions for each.

## The licence

The finder's code and Google's older package with the same family of models are both under Apache 2.0, which allows commercial use. Google's model card for the exact file should be read once by whoever signs this off.

## What is ready

| File | What it does |
|---|---|
| `care_web/motion/motion.mjs` | Angles for nine movements, the best of three tries, counting, and the rule that under 10 degrees is "about the same". No browser in it |
| `care_web/motion/motion.test.mjs` | Its tests: `node --test care_web/motion/motion.test.mjs` |
| `care_web/motion/camera.mjs` | The camera and the finder |
| `care_web/trial/` | The trial page |
