// Selam, the Avenue Rush runner, in the style of Ethiopian traditional
// painting: white habesha kemis with tibeb borders, netela shawl, big round
// hair, large almond eyes glancing sideways. Faces -z (away from the chase
// camera), feet at y = 0, about 1.8 units tall.
import { ball, box, rod, limb, finalize, armature, clip } from './lib.js';

const SKIN = [168, 92, 54], HAIR = [30, 22, 20], WHITE = [246, 242, 230], BLUE = [38, 70, 168],
  RED = [200, 40, 40], GOLD = [236, 178, 40], GREEN = [40, 130, 70], INK = [28, 20, 14], CLOTH = [232, 226, 210];

// Bones: [head, tail, parent] in game coordinates
const BONES = {
  hips: [[0, 0.82, 0], [0, 1.0, 0], null],
  spine: [[0, 1.0, 0], [0, 1.4, 0], 'hips'],
  head: [[0, 1.42, 0], [0, 1.85, 0], 'spine'],
  'upperarm.L': [[-0.23, 1.34, 0], [-0.26, 1.1, 0], 'spine'],
  'forearm.L': [[-0.26, 1.1, 0], [-0.27, 0.9, 0], 'upperarm.L'],
  'upperarm.R': [[0.23, 1.34, 0], [0.26, 1.1, 0], 'spine'],
  'forearm.R': [[0.26, 1.1, 0], [0.27, 0.9, 0], 'upperarm.R'],
  'thigh.L': [[-0.09, 0.84, 0], [-0.1, 0.48, 0], 'hips'],
  'shin.L': [[-0.1, 0.48, 0], [-0.1, 0.12, 0], 'thigh.L'],
  'thigh.R': [[0.09, 0.84, 0], [0.1, 0.48, 0], 'hips'],
  'shin.R': [[0.1, 0.48, 0], [0.1, 0.12, 0], 'thigh.R'],
};

function body() {
  // legs: cloth thighs (inside the dress), bare shins, feet in red sandals
  for (const [s, x] of [['L', -0.1], ['R', 0.1]]) {
    limb('thigh' + s, [x * 0.9, 0.84, 0], [x, 0.48, 0], 0.08, 0.07, CLOTH, { bone: 'thigh.' + s, ink: 0 });
    limb('shin' + s, [x, 0.48, 0], [x, 0.13, 0], 0.062, 0.05, SKIN, { bone: 'shin.' + s });
    box('foot' + s, [x, 0.065, -0.05], [0.1, 0.08, 0.22], SKIN, { bone: 'shin.' + s, bevel: 0.025 });
    box('sandal' + s, [x, 0.016, -0.05], [0.12, 0.03, 0.25], RED, { bone: 'shin.' + s, bevel: 0.01, ink: 0.008 });
  }
  // habesha kemis: flared skirt with tibeb hem, front strip and fold lines
  rod('skirt', [0, 0.32, 0], [0, 1.02, 0], 0.36, 0.2, WHITE, { bone: 'hips', seg: 20, ink: 0.014 });
  rod('hemGold', [0, 0.3, 0], [0, 0.335, 0], 0.37, 0.365, GOLD, { bone: 'hips', seg: 20, ink: 0 });
  rod('hemBlue', [0, 0.335, 0], [0, 0.45, 0], 0.362, 0.34, BLUE, { bone: 'hips', seg: 20, ink: 0 });
  rod('hemRed', [0, 0.45, 0], [0, 0.475, 0], 0.342, 0.337, RED, { bone: 'hips', seg: 20, ink: 0 });
  for (let k = 0; k < 4; k++) {
    // small diamonds in the blue band, like woven tibeb
    const a = -0.5 + k * 0.33;
    ball('tibeb' + k, [Math.sin(a) * 0.358, 0.39, -Math.cos(a) * 0.358], [0.028, 0.035, 0.012], GOLD, { bone: 'hips', seg: 6, ink: 0, flat: true });
    ball('tibebB' + k, [Math.sin(a + Math.PI) * 0.358, 0.39, -Math.cos(a + Math.PI) * 0.358], [0.028, 0.035, 0.012], GOLD, { bone: 'hips', seg: 6, ink: 0, flat: true });
  }
  box('frontStrip', [0, 0.72, -0.27], [0.08, 0.56, 0.02], BLUE, { bone: 'hips', bevel: 0, ink: 0, flat: true });
  for (let k = 0; k < 10; k++) {
    const a = (k / 10) * Math.PI * 2 + 0.31;
    rod('fold' + k, [Math.sin(a) * 0.2, 1.0, Math.cos(a) * 0.2], [Math.sin(a) * 0.335, 0.5, Math.cos(a) * 0.335], 0.006, 0.006, INK, { bone: 'hips', seg: 4, ink: 0, flat: true });
  }
  box('sash', [0, 1.0, 0], [0.38, 0.07, 0.25], GREEN, { bone: 'hips', bevel: 0.015, ink: 0.008 });
  // bodice + netela shawl over the back with its woven border
  box('bodice', [0, 1.19, 0], [0.36, 0.42, 0.22], WHITE, { bone: 'spine', bevel: 0.05 });
  box('neckTibeb', [0, 1.29, -0.112], [0.08, 0.2, 0.02], BLUE, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('neckTibebR', [0, 1.36, -0.114], [0.2, 0.035, 0.02], RED, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('crossV', [0, 1.33, -0.124], [0.018, 0.05, 0.012], GOLD, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('crossH', [0, 1.34, -0.124], [0.042, 0.016, 0.012], GOLD, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('netela', [0, 1.2, 0.13], [0.46, 0.4, 0.06], WHITE, { bone: 'spine', bevel: 0.025 });
  box('netelaBlue', [0, 1.03, 0.163], [0.46, 0.06, 0.012], BLUE, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('netelaRed', [0, 1.075, 0.163], [0.46, 0.018, 0.012], RED, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  box('netelaGold', [0, 0.995, 0.163], [0.46, 0.018, 0.012], GOLD, { bone: 'spine', bevel: 0, ink: 0, flat: true });
  for (const x of [-0.13, 0, 0.13]) rod('netFold' + x, [x, 1.38, 0.162], [x * 1.12, 1.09, 0.164], 0.005, 0.005, INK, { bone: 'spine', seg: 4, ink: 0, flat: true });
  limb('shoulders', [-0.17, 1.36, 0.02], [0.17, 1.36, 0.02], 0.085, 0.085, WHITE, { bone: 'spine' });
  // arms: white sleeves, brown hands
  for (const [s, x] of [['L', -1], ['R', 1]]) {
    limb('upper' + s, [x * 0.23, 1.34, 0], [x * 0.26, 1.1, 0], 0.066, 0.058, WHITE, { bone: 'upperarm.' + s });
    limb('fore' + s, [x * 0.26, 1.1, 0], [x * 0.27, 0.92, 0], 0.056, 0.05, WHITE, { bone: 'forearm.' + s });
    ball('hand' + s, [x * 0.27, 0.87, 0], 0.055, SKIN, { bone: 'forearm.' + s, seg: 10 });
  }
  // neck, head, hair, face
  rod('neck', [0, 1.38, 0], [0, 1.5, 0], 0.052, 0.048, SKIN, { bone: 'head', ink: 0 });
  ball('head', [0, 1.6, -0.01], [0.118, 0.135, 0.125], SKIN, { bone: 'head', seg: 20 });
  ball('hair', [0, 1.73, 0.06], [0.215, 0.185, 0.2], HAIR, { bone: 'head', seg: 20, ink: 0.014 });
  for (const [s, x] of [['L', -1], ['R', 1]]) {
    ball('eye' + s, [x * 0.052, 1.605, -0.112], [0.046, 0.026, 0.02], WHITE, { bone: 'head', seg: 12, ink: 0.006 });
    ball('pupil' + s, [x * 0.052 + 0.014, 1.605, -0.127], [0.022, 0.022, 0.012], INK, { bone: 'head', seg: 10, ink: 0, flat: true });
    ball('lid' + s, [x * 0.052, 1.63, -0.118], [0.05, 0.007, 0.012], INK, { bone: 'head', seg: 8, ink: 0, flat: true });
    ball('brow' + s, [x * 0.054, 1.66, -0.113], [0.045, 0.008, 0.01], INK, { bone: 'head', seg: 8, ink: 0, flat: true });
    ball('ear' + s, [x * 0.118, 1.555, 0], 0.022, GOLD, { bone: 'head', seg: 8, ink: 0.005 });
  }
  box('nose', [0, 1.575, -0.13], [0.014, 0.05, 0.016], [140, 72, 40], { bone: 'head', bevel: 0, ink: 0, flat: true });
  ball('mouth', [0, 1.52, -0.117], [0.026, 0.009, 0.01], [140, 40, 36], { bone: 'head', seg: 8, ink: 0, flat: true });
}

// ---- animation
const S = { leg: 1, arm: 1 }; // flip if a bone's local X axis points the other way
function runPose(ph) {
  const p = {};
  for (const [s, off] of [['L', 0], ['R', Math.PI]]) {
    const sw = Math.sin(ph + off);
    const thigh = sw * 0.65;
    const knee = 0.25 + 0.95 * (0.5 - 0.5 * sw);
    p['thigh.' + s] = { r: [S.leg * thigh, 0, 0] };
    p['shin.' + s] = { r: [-S.leg * knee, 0, 0] };
    const aw = Math.sin(ph + off + Math.PI);
    p['upperarm.' + s] = { r: [S.arm * aw * 0.7, 0, 0] };
    p['forearm.' + s] = { r: [S.arm * 1.1, 0, 0] };
  }
  p.hips = { l: [0, Math.abs(Math.sin(ph * 2)) * 0.045 - 0.02, 0] };
  p.spine = { r: [0.08, 0, 0] };
  return p;
}

export function buildSelam() {
  body();
  const rig = armature('SelamRig', BONES);
  const mesh = finalize('Selam', rig);

  // run: one stride every 20 frames (30 fps), looping
  const run = [];
  for (let f = 0; f <= 20; f += 2.5) run.push([f, runPose((f / 20) * Math.PI * 2)]);
  clip(rig, 'run', run);

  // idle on the title screen: breathe and wave
  const idle = [];
  for (let f = 0; f <= 40; f += 5) {
    const w = Math.sin((f / 40) * Math.PI * 4);
    idle.push([f, {
      hips: { l: [0, Math.sin((f / 40) * Math.PI * 2) * 0.01, 0] },
      'upperarm.R': { r: [S.arm * 2.6, 0, 0] },
      'forearm.R': { r: [S.arm * (0.3 + w * 0.45), 0, 0] },
      'upperarm.L': { r: [S.arm * 0.1, 0, 0] },
      'forearm.L': { r: [S.arm * 0.25, 0, 0] },
    }]);
  }
  clip(rig, 'idle', idle);

  // jump: tuck the legs, throw the arms up
  const tuck = {
    'thigh.L': { r: [S.leg * 1.05, 0, 0] }, 'shin.L': { r: [-S.leg * 1.55, 0, 0] },
    'thigh.R': { r: [S.leg * 0.35, 0, 0] }, 'shin.R': { r: [-S.leg * 1.4, 0, 0] },
    'upperarm.L': { r: [S.arm * 2.5, 0, 0] }, 'forearm.L': { r: [S.arm * 0.3, 0, 0] },
    'upperarm.R': { r: [S.arm * 2.4, 0, 0] }, 'forearm.R': { r: [S.arm * 0.35, 0, 0] },
  };
  clip(rig, 'jump', [[0, tuck], [10, tuck]]);

  // slide: drop low, legs forward, lean back
  const slide = {
    hips: { l: [0, -0.5, 0] },
    spine: { r: [-0.45, 0, 0] },
    head: { r: [0.3, 0, 0] },
    'thigh.L': { r: [S.leg * 1.35, 0, 0] }, 'shin.L': { r: [-S.leg * 0.15, 0, 0] },
    'thigh.R': { r: [S.leg * 1.2, 0, 0] }, 'shin.R': { r: [-S.leg * 0.35, 0, 0] },
    'upperarm.L': { r: [-S.arm * 0.6, 0, 0] }, 'forearm.L': { r: [S.arm * 0.3, 0, 0] },
    'upperarm.R': { r: [-S.arm * 0.6, 0, 0] }, 'forearm.R': { r: [S.arm * 0.3, 0, 0] },
  };
  clip(rig, 'slide', [[0, slide], [10, slide]]);

  // fall: knocked back onto the street
  const fall = {
    hips: { r: [-1.25, 0, 0], l: [0, -0.62, 0.15] },
    spine: { r: [-0.2, 0, 0] },
    head: { r: [0.35, 0, 0] },
    'thigh.L': { r: [S.leg * 1.1, 0, 0] }, 'shin.L': { r: [-S.leg * 0.4, 0, 0] },
    'thigh.R': { r: [S.leg * 0.6, 0, 0] }, 'shin.R': { r: [-S.leg * 1.0, 0, 0] },
    'upperarm.L': { r: [S.arm * 1.8, 0, 0] }, 'forearm.L': { r: [S.arm * 0.5, 0, 0] },
    'upperarm.R': { r: [S.arm * 2.2, 0, 0] }, 'forearm.R': { r: [S.arm * 0.4, 0, 0] },
  };
  clip(rig, 'fall', [[0, {}], [8, fall], [20, fall]]);

  rig.animation_data.action = D.actions.get('run');
  return { rig: rig.name, mesh: mesh.name, verts: mesh.data.vertices.length, tris: mesh.data.polygons.length };
}
