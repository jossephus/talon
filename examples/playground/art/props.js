// Static Avenue Rush models. Each is built at the origin (feet / centre at
// y = 0) in game coordinates, then joined, baked and exported on its own.
import { ball, box, rod, finalize } from './lib.js';

const WOOD = [150, 96, 54], WOOD_DARK = [110, 70, 38], WHITE = [246, 242, 230], BLUE = [38, 70, 168],
  RED = [200, 40, 40], GOLD = [236, 178, 40], GOLD_HI = [255, 224, 120], GREEN = [40, 130, 70],
  TIRE = [34, 30, 28], BUS_BLUE = [40, 96, 190], BUS_WHITE = [246, 244, 236], GLASS = [62, 74, 86],
  TAIL = [230, 50, 40], CLAY = [48, 34, 28], PALE = [214, 206, 186];

// Coin, facing the camera (axis along z), centred on the origin
export function coin() {
  rod('coin', [0, 0, -0.035], [0, 0, 0.035], 0.24, 0.24, GOLD, { seg: 18, ink: 0.014 });
  rod('coinFace', [0, 0, -0.05], [0, 0, 0.05], 0.15, 0.15, GOLD_HI, { seg: 18, ink: 0, flat: true });
  box('coinMark', [0, 0, 0.052], [0.05, 0.16, 0.01], GOLD, { bevel: 0, ink: 0, flat: true });
  box('coinMarkB', [0, 0, -0.052], [0.05, 0.16, 0.01], GOLD, { bevel: 0, ink: 0, flat: true });
  return finalize('Coin');
}

// Wooden market cart loaded with produce: jump it
export function cart() {
  box('bed', [0, 0.48, 0], [1.8, 0.14, 1.0], WOOD, { bevel: 0.03 });
  box('back', [0, 0.64, 0.47], [1.8, 0.2, 0.06], WOOD_DARK, { bevel: 0.015 });
  box('front', [0, 0.64, -0.47], [1.8, 0.2, 0.06], WOOD_DARK, { bevel: 0.015 });
  box('sideL', [-0.88, 0.64, 0], [0.06, 0.2, 1.0], WOOD_DARK, { bevel: 0.015 });
  box('sideR', [0.88, 0.64, 0], [0.06, 0.2, 1.0], WOOD_DARK, { bevel: 0.015 });
  for (const x of [-0.6, 0, 0.6]) box('plank' + x, [x, 0.556, 0.48], [0.03, 0.2, 0.02], WOOD, { bevel: 0, ink: 0, flat: true });
  for (const x of [-0.76, 0.76]) {
    rod('wheel' + x, [x - 0.06, 0.24, 0.1], [x + 0.06, 0.24, 0.1], 0.24, 0.24, WOOD_DARK, { seg: 14 });
    rod('hub' + x, [x - 0.09, 0.24, 0.1], [x + 0.09, 0.24, 0.1], 0.06, 0.06, WOOD, { seg: 8, ink: 0 });
  }
  rod('handleL', [-0.6, 0.55, -0.5], [-0.65, 0.75, -1.2], 0.03, 0.03, WOOD_DARK, { seg: 6 });
  rod('handleR', [0.6, 0.55, -0.5], [0.65, 0.75, -1.2], 0.03, 0.03, WOOD_DARK, { seg: 6 });
  // produce: tomatoes, onions, cabbages, a mesob basket
  const fruit = [[-0.6, RED], [-0.3, GOLD], [0.25, GREEN], [0.55, RED]];
  for (const [x, c] of fruit) {
    ball('f' + x, [x, 0.68, -0.15], 0.15, c, { seg: 10 });
    ball('g' + x, [x + 0.12, 0.66, 0.2], 0.12, c, { seg: 8 });
  }
  rod('mesob', [-0.05, 0.56, 0.05], [-0.05, 0.86, 0.05], 0.2, 0.16, [214, 170, 80], { seg: 12 });
  ball('mesobLid', [-0.05, 0.92, 0.05], [0.2, 0.14, 0.2], RED, { seg: 12 });
  return finalize('Cart');
}

// Festival banner woven with tibeb on two poles: slide under it
export function banner() {
  for (const x of [-1.05, 1.05]) {
    rod('pole' + x, [x, 0, 0], [x, 2.5, 0], 0.06, 0.05, WOOD_DARK, { seg: 8 });
    ball('top' + x, [x, 2.55, 0], 0.08, GOLD, { seg: 8 });
  }
  rod('rope', [-1.05, 2.38, 0], [1.05, 2.38, 0], 0.014, 0.014, [120, 90, 60], { seg: 4, ink: 0 });
  rod('ropeL', [-1.02, 2.38, 0], [-0.9, 1.88, 0], 0.012, 0.012, [120, 90, 60], { seg: 4, ink: 0 });
  rod('ropeR', [1.02, 2.38, 0], [0.9, 1.88, 0], 0.012, 0.012, [120, 90, 60], { seg: 4, ink: 0 });
  box('cloth', [0, 1.62, 0], [2.0, 0.52, 0.05], WHITE, { bevel: 0.012 });
  const T = [BLUE, RED, GOLD, GREEN];
  for (let k = 0; k < 8; k++) {
    const x = -0.875 + k * 0.25;
    box('tib' + k, [x, 1.5, 0.033], [0.2, 0.14, 0.012], T[k % 4], { bevel: 0, ink: 0, flat: true });
    box('tibB' + k, [x, 1.5, -0.033], [0.2, 0.14, 0.012], T[k % 4], { bevel: 0, ink: 0, flat: true });
    ball('dia' + k, [x, 1.5, 0.042], [0.04, 0.045, 0.006], WHITE, { seg: 4, ink: 0, flat: true });
  }
  for (const z of [0.033, -0.033]) {
    box('bandB' + z, [0, 1.72, z], [2.0, 0.05, 0.012], BLUE, { bevel: 0, ink: 0, flat: true });
    box('bandR' + z, [0, 1.8, z], [2.0, 0.025, 0.012], RED, { bevel: 0, ink: 0, flat: true });
  }
  return finalize('Banner');
}

// Blue and white Addis minibus taxi, rear towards the runner (+z): dodge it
export function minibus() {
  box('lower', [0, 0.85, 0], [1.95, 0.9, 4.4], BUS_BLUE, { bevel: 0.06 });
  box('upper', [0, 1.72, 0], [1.95, 0.86, 4.4], BUS_WHITE, { bevel: 0.08 });
  box('roof', [0, 2.2, -0.1], [1.8, 0.12, 4.0], BUS_WHITE, { bevel: 0.04 });
  box('rack', [0, 2.33, -0.3], [1.5, 0.08, 2.4], [90, 90, 96], { bevel: 0.02 });
  box('rearWin', [0, 1.78, 2.205], [1.5, 0.58, 0.02], GLASS, { bevel: 0, ink: 0.006 });
  for (const x of [-0.985, 0.985]) {
    for (const z of [-1.4, -0.3, 0.8, 1.7]) box('win' + x + z, [x, 1.8, z], [0.02, 0.5, 0.85], GLASS, { bevel: 0, ink: 0.006 });
  }
  box('stripe', [0, 1.3, 2.205], [1.95, 0.08, 0.02], BUS_WHITE, { bevel: 0, ink: 0, flat: true });
  for (const x of [-0.8, 0.8]) box('tail' + x, [x, 0.95, 2.21], [0.22, 0.26, 0.03], TAIL, { bevel: 0, ink: 0.005 });
  box('plate', [0, 0.62, 2.21], [0.5, 0.16, 0.02], [240, 220, 120], { bevel: 0, ink: 0.005 });
  box('bumper', [0, 0.42, 2.25], [1.95, 0.16, 0.12], [50, 50, 52], { bevel: 0.02 });
  box('front', [0, 0.9, -2.3], [1.9, 0.9, 0.25], BUS_BLUE, { bevel: 0.08 });
  for (const z of [-1.5, 1.4]) for (const x of [-0.95, 0.95]) {
    rod('tire' + x + z, [x - 0.12, 0.38, z], [x + 0.12, 0.38, z], 0.38, 0.38, TIRE, { seg: 14 });
    rod('rim' + x + z, [x - 0.14, 0.38, z], [x + 0.14, 0.38, z], 0.16, 0.16, PALE, { seg: 10, ink: 0 });
  }
  return finalize('Minibus');
}

// Jebena coffee pot: the coin-magnet power-up
export function jebena() {
  ball('pot', [0, 0, 0], [0.24, 0.22, 0.24], CLAY, { seg: 14 });
  rod('neck', [0, 0.12, 0], [0, 0.44, 0], 0.075, 0.05, CLAY, { seg: 10 });
  rod('spout', [0.16, 0.02, 0], [0.34, 0.27, 0], 0.045, 0.025, CLAY, { seg: 8 });
  rod('handle', [-0.06, 0.38, 0], [-0.27, 0.1, 0], 0.03, 0.03, CLAY, { seg: 6 });
  ball('stopper', [0, 0.48, 0], [0.06, 0.05, 0.06], [180, 120, 60], { seg: 8 });
  rod('band', [0, -0.02, 0], [0, 0.04, 0], 0.245, 0.24, GOLD, { seg: 14, ink: 0, flat: true });
  return finalize('Jebena');
}

// Shield: woven blue orb wrapped in tibeb bands
export function shieldOrb() {
  ball('orb', [0, 0, 0], 0.28, BLUE, { seg: 14 });
  rod('bandG', [0, -0.035, 0], [0, 0.035, 0], 0.292, 0.292, GOLD, { seg: 16, ink: 0, flat: true });
  rod('bandR', [0, 0.06, 0], [0, 0.085, 0], 0.278, 0.274, RED, { seg: 16, ink: 0, flat: true });
  rod('bandR2', [0, -0.085, 0], [0, -0.06, 0], 0.274, 0.278, RED, { seg: 16, ink: 0, flat: true });
  ball('shine', [-0.1, 0.12, 0.2], [0.06, 0.05, 0.03], WHITE, { seg: 6, ink: 0, flat: true });
  return finalize('ShieldOrb');
}
