# Avenue Rush art

Blender build scripts for the models in `../assets/` (Selam, the coin, the
market cart, the festival banner, the minibus taxi, the jebena and the shield
orb). They run in Blender through Baku (the `ba` CLI), whose
`script.run` takes bpy-style JavaScript.

```sh
cd examples/playground/art
ba session.reset --session avenue-assets
ba script.run --session avenue-assets --json \
  "{\"root\":\"$PWD/..\",\"module_paths\":[\"$PWD\"],\"code\":\"import {buildAll} from './build.js'; return buildAll('$PWD/../assets')\"}"
python3 glbinfo.py ../assets/selam.glb   # meshes, skin, clips, colours
```

- `lib.js`: shape helpers in game coordinates, baking, ink hulls, rig and clip helpers.
- `selam.js`: the runner, her 11-bone rig and the `run`, `idle`, `jump`, `slide` and `fall` clips.
- `props.js`: the static models.
- `export.js`: lean glTF export (positions, vertex colours, skin, animations).

raylib draws models unlit, so the painted look is baked in: each part's flat
colour is shaded in three bands by face direction and stored as vertex
colours, and the black ink outline is an inverted hull (a copy pushed out
along the normals with its faces flipped). The colours are stored exactly as
the game should show them: the glTF exporter writes the numbers unchanged and
raylib displays them unchanged.
