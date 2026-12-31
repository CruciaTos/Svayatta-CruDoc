import { checkText, implantReport } from './checks.js';
import { implantName } from './library.js';

export function planSummary(plan, measures, found, reports) {
  const lines = ['Implant plan'];

  // Nerve canal line
  const rightPts = plan?.nerves?.right;
  const leftPts = plan?.nerves?.left;

  const rightStr = rightPts && rightPts.length > 0
    ? `right traced (${rightPts.length} points)`
    : 'right not traced';
  const leftStr = leftPts && leftPts.length > 0
    ? `left traced (${leftPts.length} points)`
    : 'left not traced';

  lines.push(`Nerve canal: ${rightStr}, ${leftStr}`);

  // Implants
  const implants = plan?.implants || [];
  const own = reports || implants.map((_, i) => implantReport({ implants, nerves: [rightPts, leftPts] }, i));

  implants.forEach((im, idx) => {
    const num = idx + 1;
    const diam = im.diameter != null ? im.diameter.toFixed(1) : '–';
    const len = im.length != null ? im.length.toFixed(1) : '–';
    const jaw = im.jaw === 'upper' ? 'upper jaw' : 'lower jaw';
    const tiltAP = im.tiltAP != null ? Math.round(im.tiltAP) : 0;
    const tiltLR = im.tiltLR != null ? Math.round(im.tiltLR) : 0;

    const name = implantName(im);
    lines.push(`Implant ${num}: ${name ? `${name}, ` : ''}${diam} x ${len} mm, ${jaw}, tilt A-P ${tiltAP}°, L-R ${tiltLR}°`);

    // The same checks and words as on screen.
    for (const it of own[idx]?.items || []) lines.push(`  ${checkText(it)}`);

    // Bone width / height measurements if available
    const m = measures ? measures[idx] : null;
    if (m) {
      const wc = m.widthCrest != null ? m.widthCrest.toFixed(1) : '–';
      const wm = m.widthMid != null ? m.widthMid.toFixed(1) : '–';
      const isUpper = im.jaw === 'upper';
      const hRoof = isUpper ? 'height to the sinus floor' : 'height to the canal roof';
      const hVal = isUpper
        ? (m.heightToFloor != null ? m.heightToFloor.toFixed(1) : '–')
        : (m.heightToNerve != null ? m.heightToNerve.toFixed(1) : '–');

      lines.push(`  Bone width ${wc} mm near the crest, ${wm} mm at mid; ${hRoof} ${hVal} mm`);
    }
  });

  // Found automatically
  if (found && found.length > 0) {
    const count = found.length;
    const objWord = count === 1 ? 'object' : 'objects';
    const sizes = found.map((f) => {
      const dims = f.sizeMm || [0, 0, 0];
      const x = dims[0] != null ? dims[0].toFixed(1) : '–';
      const y = dims[1] != null ? dims[1].toFixed(1) : '–';
      const z = dims[2] != null ? dims[2].toFixed(1) : '–';
      return `${x} x ${y} x ${z} mm`;
    });
    lines.push(`Found automatically: ${count} metal or very dense ${objWord} (${sizes.join(', ')})`);
  }

  return lines.join('\n');
}

