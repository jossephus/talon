"""Print a summary of a .glb: meshes, attributes, skins, animations."""
import json, struct, sys
data = open(sys.argv[1], 'rb').read()
n = struct.unpack_from('<I', data, 12)[0]
j = json.loads(data[20:20 + n])
for m in j.get('meshes', []):
    for p in m['primitives']:
        print('mesh', m.get('name'), sorted(p['attributes']), 'material', p.get('material'))
print('skins', [(s.get('name'), len(s['joints'])) for s in j.get('skins', [])])
print('animations', [(a.get('name'), len(a['channels'])) for a in j.get('animations', [])])
print('materials', [m.get('name') for m in j.get('materials', [])])
# distinct vertex colours (0-255) of the first primitive
acc = j['accessors'][j['meshes'][0]['primitives'][0]['attributes']['COLOR_0']]
bv = j['bufferViews'][acc['bufferView']]
off = 20 + n + 8 + bv.get('byteOffset', 0) + acc.get('byteOffset', 0)
fmt, size, scale = {5121: ('B', 1, 255), 5123: ('H', 2, 65535), 5126: ('f', 4, 1)}[acc['componentType']]
comps = 3 if acc['type'] == 'VEC3' else 4
stride = bv.get('byteStride', size * comps)
cols = set()
for i in range(acc['count']):
    v = struct.unpack_from('<' + fmt * comps, data, off + i * stride)
    cols.add(tuple(round(x / scale * 255) for x in v[:3]))
print('colours', len(cols), sorted(cols)[:10])
