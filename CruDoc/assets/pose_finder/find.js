/* Finds the 33 body points on a photo, once as it is and once mirrored. The app calls look(3) and then reads
   answers[3]: {plain, mirror}, each a list of [x, y, seen] from 0 to 1, or null when nobody was found.
   See lib/features/therapy/data/posture/page_posture_detector.dart. */
import {FilesetResolver, PoseLandmarker} from './vision_bundle.js';

const LARGEST = 1280;

// The processor, not the graphics card: one photo takes a fraction of a second, and it works on every computer.
const ready = FilesetResolver.forVisionTasks('.').then((files) => PoseLandmarker.createFromOptions(files, {
  baseOptions: {modelAssetPath: './pose.task', delegate: 'CPU'}, runningMode: 'IMAGE', numPoses: 1,
})).then((finder) => {
  // The first look is the slow one, so it is spent on nothing before a photo comes.
  const blank = document.createElement('canvas');
  blank.width = blank.height = 256;
  blank.getContext('2d').fillRect(0, 0, 256, 256);
  finder.detect(blank);
  return finder;
});
// Said to whoever asks for a photo.
ready.catch(() => {});

async function find(id) {
  const [finder, photo] = await Promise.all([
    ready,
    // Turned the right way up, as the app shows it.
    fetch(`photo-${id}`).then((r) => r.blob()).then((b) => createImageBitmap(b, {imageOrientation: 'from-image'})),
  ]);
  const scale = Math.min(1, LARGEST / Math.max(photo.width, photo.height));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(photo.width * scale);
  canvas.height = Math.round(photo.height * scale);
  const pen = canvas.getContext('2d', {willReadFrequently: true});
  // Shrunk roughly, a large photo turns grainy, and level hips were read 6 degrees off.
  pen.imageSmoothingQuality = 'high';
  const look = (mirrored) => {
    pen.setTransform(mirrored ? -1 : 1, 0, 0, 1, mirrored ? canvas.width : 0, 0);
    pen.drawImage(photo, 0, 0, canvas.width, canvas.height);
    return finder.detect(canvas).landmarks[0]?.map((p) => [p.x, p.y, p.visibility ?? 0]) ?? null;
  };
  const found = {plain: look(false), mirror: look(true)};
  photo.close();
  return found;
}

window.answers = {};
window.look = (id) => {
  find(id).catch((e) => ({error: String(e?.message ?? e)})).then((a) => { window.answers[id] = JSON.stringify(a); });
  return true;
};
