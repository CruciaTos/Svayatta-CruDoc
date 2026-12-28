# Measuring the X-ray second read

Nobody knows yet how often it is right. This is how to find out. Until it is done, every finding is accepted one at a time, and no patient sees any of it.

## What you need

- 200 X-rays: full-mouth and small ones, from several machines, healthy mouths included. Each patient has agreed to this use, separately from their care, and could say no.
- No names on the pictures or in the file names. Number them.
- Three dentists: two mark every X-ray without seeing each other's marks or the AI's, and the third settles the differences.
- Keep these 200 only for testing. Never train on them.

## The files

`images.csv` lists every X-ray, one with nothing wrong too:

```
image,type,machine
001.png,OPG,Vatech
```

Each dentist's marks, one line for each problem:

```
image,kind,tooth,x0,y0,x1,y1
001.png,caries,36,0.31,0.52,0.35,0.58
```

- `kind` is `caries`, `boneLoss`, `periapical` or `impacted`.
- `tooth` is the FDI number.
- The four numbers are the left, top, right and bottom of the problem, each from 0 to 1 across the picture. They can be left empty if the tooth is given.

## The steps

Run these in the `CruDoc` folder.

1. See where the two dentists differ: `dart run tool/xray_accuracy.dart compare dentist_a.csv dentist_b.csv`. The third dentist settles each one, and the result is saved as `agreed.csv`.
2. Ask the AI: `dart run tool/xray_accuracy.dart run images.csv pictures ai.csv`. This sends the pictures to Google with the key in `GEMINI_API_KEY`, and asks what the app asks. It can be stopped and run again.
3. Read the result: `dart run tool/xray_accuracy.dart score images.csv agreed.csv ai.csv > result.md`.

## Reading it

| Result | What we do |
|---|---|
| Good enough for the dentists | Improve the screen and go on |
| Good at some problems only | Switch off the weak ones |
| Poor | Use a model made for dental X-rays |

Minimum before a patient sees it: at least 8 in 10 clear problems found, and no more than one false alarm for each X-ray. The dentists set the final numbers.

"Accept all" can come back only if the second table shows that a finding it calls 80% sure is real about 8 times in 10.

A mark counts as found when it is the same problem on the same X-ray and the boxes overlap by a fifth or the tooth is the same.
