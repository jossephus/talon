// Rebuilds every Avenue Rush model and exports it to ../assets.
//   cd examples/playground/art
//   ba session.reset --session avenue-assets
//   ba script.run --session avenue-assets --json \
//     "{\"root\":\"$PWD/..\",\"module_paths\":[\"$PWD\"],\"code\":\"import {buildAll} from './build.js'; return buildAll('$PWD/../assets')\"}"
import { clearScene } from './lib.js';
import { buildSelam } from './selam.js';
import { coin, cart, banner, minibus, jebena, shieldOrb } from './props.js';
import { exportGlb } from './export.js';

export function buildAll(dir) {
  clearScene();
  const out = {};
  const s = buildSelam();
  exportGlb(dir + '/selam.glb', [s.rig, s.mesh], true);
  out.selam = s.tris;
  // props, each exported alone, then moved aside so previews don't overlap
  let x = 3;
  for (const [file, make] of [['coin', coin], ['cart', cart], ['banner', banner], ['minibus', minibus], ['jebena', jebena], ['shield', shieldOrb]]) {
    const ob = make();
    exportGlb(dir + '/' + file + '.glb', [ob.name], false);
    out[file] = ob.data.polygons.length;
    ob.location = [x, 0, 0];
    x += 3;
  }
  return out;
}
