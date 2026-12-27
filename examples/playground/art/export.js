// Export selected objects to a lean .glb for raylib: no normals, UVs or
// materials (the game is unlit and uses vertex colours), optimised animation.
import bpy from 'bpy';
export function exportGlb(path, names, animations) {
  for (const o of D.objects) o.select_set(names.includes(o.name));
  C.view_layer.objects.active = D.objects.get(names[0]);
  bpy.ops.export_scene.gltf({
    filepath: path, export_format: 'GLB', use_selection: true,
    export_normals: false, export_texcoords: false, export_tangents: false,
    export_materials: 'NONE', export_vertex_color: 'ACTIVE', export_all_vertex_colors: false,
    export_animations: animations, export_animation_mode: 'ACTIONS', export_optimize_animation_size: true,
    export_apply: true, export_yup: true,
  });
  return path;
}
