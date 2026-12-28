/* The camera and the body-point finder, in the browser. The pictures never leave the page: nothing here
   can send anything, and the page's own rules (its CSP) allow no other address. */
import {FilesetResolver, PoseLandmarker} from './vision_bundle.mjs';

/** Opens the finder. Answers {find(video, t) -> 33 points or null, on: 'GPU' | 'CPU'}. */
export async function openFinder(base) {
  const files = await FilesetResolver.forVisionTasks(base);
  const open = (delegate) => PoseLandmarker.createFromOptions(files, {
    baseOptions: {modelAssetPath: `${base}/pose.task`, delegate}, runningMode: 'VIDEO', numPoses: 1,
  });
  let on = 'GPU', finder;
  try { finder = await open(on); } catch { on = 'CPU'; finder = await open(on); }
  let last = -1;
  return {on, close: () => finder.close(), find(video, t) {
    // it refuses a time that does not move forward
    last = Math.max(last + 1, Math.round(t));
    return finder.detectForVideo(video, last).landmarks[0] ?? null;
  }};
}

/** Puts the camera in [video]. Throws an Error whose message can be shown. */
export async function openCamera(video, facingMode) {
  if (!navigator.mediaDevices?.getUserMedia) throw Error('This browser cannot use the camera. Open the page in Chrome or Safari.');
  let stream;
  try {
    stream = await navigator.mediaDevices.getUserMedia({audio: false, video: {facingMode, width: {ideal: 640}, height: {ideal: 480}, frameRate: {ideal: 30}}});
  } catch (e) {
    throw Error({NotAllowedError: 'The camera was not allowed. Allow it for this page, then try again.', NotFoundError: 'No camera was found.',
      NotReadableError: 'Another app is using the camera. Close it, then try again.'}[e.name] ?? `The camera did not open (${e.name}).`);
  }
  closeCamera(video);
  video.srcObject = stream;
  await video.play();
}

export function closeCamera(video) {
  video.srcObject?.getTracks().forEach((t) => t.stop());
  video.srcObject = null;
}

/** Runs [each](points, t) for every new picture until the answer's stop() is called. */
export function watch(video, finder, each) {
  let on = true, seen = -1;
  const step = () => {
    if (!on) return;
    if (video.readyState >= 2 && video.currentTime !== seen) {
      seen = video.currentTime;
      const t = performance.now();
      each(finder.find(video, t), t);
    }
    requestAnimationFrame(step);
  };
  requestAnimationFrame(step);
  return {stop() { on = false; }};
}
