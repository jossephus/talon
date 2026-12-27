// Shared helpers for building the Avenue Rush models in Blender (run with Baku:
// `ba script.run`). Shapes are given in game coordinates (x right, y up, z
// towards the camera) and converted to Blender's (x, -z, y); the glTF exporter
// converts back, so the .glb is in game coordinates.
//
// raylib draws models unlit, so the painted look is baked in:
//  - each part gets a flat colour, shaded in three bands by face direction
//    and stored as vertex colours (COLOR_0);
//  - an ink outline is an "inverted hull": a copy pushed out along the normals,
//    flipped, and coloured black. Back-face culling hides it except at the rim.
import bpy from 'bpy';
import { Vector } from 'mathutils';

export const g = (x, y, z) => [x, -z, y];
export const INK = [28, 20, 14];

// Light comes from above, a little left, and from the camera side (+z), so the
// faces the chase camera sees are the lit ones.
const L = new Vector(g(-0.35, 0.78, 0.52)).normalized();

export function clearScene() {
  for (const o of [...D.objects]) D.objects.remove(o);
  for (const m of [...D.meshes]) D.meshes.remove(m);
  for (const a of [...D.armatures]) D.armatures.remove(a);
  for (const a of [...D.actions]) D.actions.remove(a);
}

function tag(ob, col, opts = {}) {
  ob['col'] = col;
  ob['ink'] = opts.ink ?? 0.012;
  ob['bone'] = opts.bone ?? '';
  ob['flat'] = opts.flat ? 1 : 0;
  if (opts.smooth !== false) for (const p of ob.data.polygons) p.use_smooth = true;
  return ob;
}

// Ellipsoid: centre, radii (game axes), colour
export function ball(name, c, r, col, opts = {}) {
  const seg = opts.seg ?? 16;
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, location: g(...c), segments: seg, ring_count: Math.max(6, Math.round(seg * 0.6)) });
  const ob = C.active_object; ob.name = name;
  const rr = Array.isArray(r) ? r : [r, r, r];
  ob.scale = [rr[0], rr[2], rr[1]];
  return tag(ob, col, opts);
}

// Box with softened edges
export function box(name, c, s, col, opts = {}) {
  bpy.ops.mesh.primitive_cube_add({ size: 1, location: g(...c) });
  const ob = C.active_object; ob.name = name;
  ob.scale = [s[0], s[2], s[1]];
  if (opts.bevel !== 0) {
    bpy.ops.object.transform_apply({ location: false, rotation: false, scale: true });
    const m = ob.modifiers.new('bevel', 'BEVEL'); m.width = opts.bevel ?? Math.min(...s) * 0.18; m.segments = 2;
  }
  return tag(ob, col, { smooth: false, ...opts });
}

// Tapered cylinder between two points (radius at a, radius at b)
export function rod(name, a, b, ra, rb, col, opts = {}) {
  const A = new Vector(g(...a)), B = new Vector(g(...b));
  const d = B.copy().sub(A); const len = d.length;
  const mid = A.copy().add(B).mul(0.5);
  bpy.ops.mesh.primitive_cone_add({ radius1: ra, radius2: rb, depth: len, location: [mid.x, mid.y, mid.z], vertices: opts.seg ?? 12, end_fill_type: opts.open ? 'NOTHING' : 'NGON' });
  const ob = C.active_object; ob.name = name;
  ob.rotation_mode = 'QUATERNION';
  ob.rotation_quaternion = d.to_track_quat('Z', 'Y');
  return tag(ob, col, opts);
}

// Capsule-ish limb: tapered rod with ball ends
export function limb(name, a, b, ra, rb, col, opts = {}) {
  rod(name, a, b, ra, rb, col, { ...opts, open: true });
  ball(name + '_a', a, ra, col, { ...opts, seg: 10 });
  ball(name + '_b', b, rb, col, { ...opts, seg: 10 });
}

function shadeK(n) {
  const d = n.dot(L);
  return d > 0.55 ? 1.08 : (d > 0.05 ? 0.9 : 0.72);
}

// Bake colours, build ink hulls, weight to bones, join into one mesh object.
export function finalize(name, armatureObj) {
  const parts = D.objects.filter(o => o.type === 'MESH' && o['col'] !== undefined && !o.name.startsWith(name));
  const out = [];
  for (const ob of parts) {
    // apply modifiers and transforms
    for (const o of D.objects) o.select_set(false);
    ob.select_set(true); C.view_layer.objects.active = ob;
    for (const m of [...ob.modifiers]) bpy.ops.object.modifier_apply({ modifier: m.name });
    bpy.ops.object.transform_apply({ location: true, rotation: true, scale: true });
    const me = ob.data;
    me.calc_normals_split && me.calc_normals_split();
    const col = ob['col'];
    const attr = me.color_attributes.new('Col', 'BYTE_COLOR', 'CORNER');
    for (const p of me.polygons) {
      const k = ob['flat'] ? 1 : shadeK(p.normal);
      // stored as-is: the glTF exporter writes these numbers and raylib shows them unchanged
      const c = [0, 1, 2].map(i => Math.min(255, col[i] * k) / 255);
      for (const li of p.loop_indices) attr.data[li].color = [c[0], c[1], c[2], 1];
    }
    const bone = ob['bone'];
    if (bone) ob.vertex_groups.new({ name: bone }).add([...Array(me.vertices.length).keys()], 1.0, 'REPLACE');
    out.push(ob);
    // ink hull
    const t = ob['ink'];
    if (t > 0) {
      const h = ob.copy(); h.data = me.copy(); h.name = ob.name + '_ink';
      C.scene.collection.objects.link(h);
      const hm = h.data;
      for (const v of hm.vertices) { const n = v.normal; v.co = [v.co.x + n.x * t, v.co.y + n.y * t, v.co.z + n.z * t]; }
      hm.flip_normals();
      const ha = hm.color_attributes.get('Col');
      const ic = INK.map(v => v / 255);
      for (let i = 0; i < ha.data.length; i++) ha.data[i].color = [ic[0], ic[1], ic[2], 1];
      out.push(h);
    }
  }
  for (const o of D.objects) o.select_set(false);
  for (const o of out) o.select_set(true);
  C.view_layer.objects.active = out[0];
  bpy.ops.object.join();
  const ob = C.active_object; ob.name = name; ob.data.name = name;
  for (const k of ['col', 'ink', 'bone', 'flat']) delete ob[k];
  if (armatureObj) {
    ob.parent = armatureObj;
    const m = ob.modifiers.new('Armature', 'ARMATURE'); m.object = armatureObj;
  }
  return ob;
}

// Armature from {name: [head, tail, parent]} in game coordinates
export function armature(name, bones) {
  const arm = D.armatures.new(name); const ro = D.objects.new(name, arm);
  C.scene.collection.objects.link(ro);
  for (const o of D.objects) o.select_set(false);
  C.view_layer.objects.active = ro; ro.select_set(true);
  bpy.ops.object.mode_set({ mode: 'EDIT' });
  for (const [bn, [h, t, p]] of Object.entries(bones)) {
    const eb = arm.edit_bones.new(bn); eb.head = g(...h); eb.tail = g(...t); eb.roll = 0;
    if (p) eb.parent = arm.edit_bones.get(p);
  }
  bpy.ops.object.mode_set({ mode: 'OBJECT' });
  return ro;
}

// One action per clip: keys = [[frame, {bone: {r:[x,y,z], l:[x,y,z]}}], ...]
export function clip(rig, name, keys) {
  rig.animation_data_create();
  const act = D.actions.new(name);
  rig.animation_data.action = act;
  for (const pb of rig.pose.bones) { pb.rotation_mode = 'XYZ'; pb.rotation_euler = [0, 0, 0]; pb.location = [0, 0, 0]; }
  for (const [f, pose] of keys) {
    for (const pb of rig.pose.bones) {
      const k = pose[pb.name] || {};
      pb.rotation_euler = k.r || [0, 0, 0];
      pb.location = k.l || [0, 0, 0];
      pb.keyframe_insert('rotation_euler', { frame: f });
      pb.keyframe_insert('location', { frame: f });
    }
  }
  act.use_fake_user = true;
  return act;
}
