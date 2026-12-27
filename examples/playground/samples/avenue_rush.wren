// AVENUE RUSH
// Selam races down a painted Addis Ababa avenue, in the style of Ethiopian
// traditional painting: ink outlines, flat colours, a warm parchment haze.
//
// Selam, the coins, the obstacles and the power-ups are .glb models built in
// Blender (examples/playground/art) and bundled with the playground under
// assets/. The street itself (buildings, trees, lamps, road) is generated here.
//
// LEFT / RIGHT  change lane      UP  jump      DOWN  slide
// ENTER / SPACE start / restart  F   show FPS

import "raylib" for Raylib, Color, Vector2, Vector3, Camera3D, CameraProjection, KeyCode, Rectangle, ShaderUniformDataType
import "math" for Math

var W = 800
var H = 450
var LANES = [-2.3, 0, 2.3]
var SPAWN_Z = -125
var FOG_START = 18
var FOG_RANGE = 100
var FOG_LEVELS = 16
var HAZE = [234, 212, 168]
var SIDES = [-1, 1]
var WHEEL_Z = [-1.5, 1.4]
var HOW_TO = [["LEFT / RIGHT", "change lane"], ["UP", "jump the market carts"], ["DOWN", "slide under banners"], ["COINS", "chain them for a combo"]]

var BASE_SPEED = 13
var MAX_SPEED = 31
var GRAVITY = 32
var JUMP_V = 9.8

// Obstacle kinds
var LOW = 0   // market cart: jump
var HIGH = 1  // festival banner: slide
var BUS = 2   // minibus taxi: change lane

// Pickup kinds
var COIN = 0
var MAGNET = 1
var SHIELD = 2

// ---------------------------------------------------------------- utilities

class U {
  static rand { Raylib.getRandomValue(0, 100000) / 100000 }
  static range(a, b) { a + (b - a) * U.rand }
  static int(a, b) { Raylib.getRandomValue(a, b) }
  static clamp(v, a, b) { v < a ? a : (v > b ? b : v) }
  static lerp(a, b, t) { a + (b - a) * t }
  static approach(a, b, rate, dt) { a + (b - a) * (1 - Math.exp(-rate * dt)) }
  static easeOutBack(t) {
    var c1 = 1.70158
    var c3 = c1 + 1
    return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2)
  }
  static easeInOut(t) { t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2 }
}

// A colour with precomputed lighting (side / front / top) and fog levels, so
// drawing never allocates.
class Shade {
  construct new(r, g, b) {
    _side = []
    _front = []
    _top = []
    for (i in 0...FOG_LEVELS) {
      var f = i / (FOG_LEVELS - 1) * 0.92
      _front.add(Shade.mix(r, g, b, 1.0, f))
      _side.add(Shade.mix(r, g, b, 0.74, f))
      _top.add(Shade.mix(r, g, b, 1.16, f))
    }
  }
  static mix(r, g, b, k, f) {
    var rr = (r * k).min(255)
    var gg = (g * k).min(255)
    var bb = (b * k).min(255)
    return Color.new(rr + (HAZE[0] - rr) * f, gg + (HAZE[1] - gg) * f, bb + (HAZE[2] - bb) * f, 255)
  }
  front(l) { _front[l] }
  side(l) { _side[l] }
  top(l) { _top[l] }
}

// Palette
class P {
  static init() {
    __ink = Shade.new(28, 20, 14)
    __white = Shade.new(246, 242, 230)
    __blue = Shade.new(38, 70, 168)
    __red = Shade.new(200, 40, 40)
    __gold = Shade.new(236, 178, 40)
    __goldHi = Shade.new(255, 224, 120)
    __green = Shade.new(40, 130, 70)
    __road = Shade.new(96, 88, 82)
    __line = Shade.new(238, 226, 196)
    __curb = Shade.new(214, 206, 186)
    __walk = Shade.new(196, 140, 92)
    __pole = Shade.new(70, 66, 62)
    __lamp = Shade.new(252, 230, 170)
    __trunk = Shade.new(96, 64, 44)
    __leafA = Shade.new(146, 92, 184)
    __leafB = Shade.new(176, 122, 210)
    __tin = Shade.new(150, 156, 160)
    __shop = Shade.new(70, 60, 56)
    __winDark = Shade.new(60, 54, 50)
    __winGlass = Shade.new(70, 110, 140)
    __wood = Shade.new(150, 96, 54)
    __woodDark = Shade.new(110, 70, 38)
    __busBlue = Shade.new(40, 96, 190)
    __clay = Shade.new(44, 32, 28)
    __basket = Shade.new(214, 170, 80)
    __paint = [
      Shade.new(214, 160, 70), Shade.new(60, 150, 150), Shade.new(214, 110, 110),
      Shade.new(110, 160, 210), Shade.new(232, 218, 186), Shade.new(150, 190, 110),
      Shade.new(200, 120, 60)
    ]
    __tall = [Shade.new(150, 175, 190), Shade.new(226, 220, 204), Shade.new(190, 170, 150)]
    __signs = [__gold, __blue, __red, __green, __white]
    __produce = [__red, __gold, __green]
  }
  static ink { __ink }
  static white { __white }
  static blue { __blue }
  static red { __red }
  static gold { __gold }
  static goldHi { __goldHi }
  static green { __green }
  static road { __road }
  static line { __line }
  static curb { __curb }
  static walk { __walk }
  static pole { __pole }
  static lamp { __lamp }
  static trunk { __trunk }
  static leafA { __leafA }
  static leafB { __leafB }
  static tin { __tin }
  static shop { __shop }
  static winDark { __winDark }
  static winGlass { __winGlass }
  static wood { __wood }
  static woodDark { __woodDark }
  static busBlue { __busBlue }
  static clay { __clay }
  static basket { __basket }
  static paint { __paint }
  static tall { __tall }
  static signs { __signs }
  static produce { __produce }
}

// 2D colours for the HUD
class C2 {
  static init() {
    __parch = Color.new(244, 230, 196, 255)
    __parchDark = Color.new(222, 198, 150, 255)
    __ink = Color.new(28, 20, 14, 255)
    __red = Color.new(190, 40, 40, 255)
    __gold = Color.new(236, 178, 40, 255)
    __blue = Color.new(38, 70, 168, 255)
    __green = Color.new(40, 130, 70, 255)
    __skyTop = Color.new(206, 168, 110, 255)
    __skyLow = Color.new(244, 224, 182, 255)
    __sun = Color.new(250, 238, 206, 255)
    __hillA = Color.new(204, 190, 140, 255)
    __hillB = Color.new(214, 198, 150, 255)
    __tmp = Color.new(0, 0, 0, 255)
    __tmp2 = Color.new(0, 0, 0, 255)
    __shadow = Color.new(58, 48, 42, 255)
    __white = Color.new(255, 255, 255, 255)
    __tib = [__blue, __red, __gold, __green]
  }
  static parch { __parch }
  static parchDark { __parchDark }
  static ink { __ink }
  static red { __red }
  static gold { __gold }
  static blue { __blue }
  static green { __green }
  static skyTop { __skyTop }
  static skyLow { __skyLow }
  static sun { __sun }
  static hillA { __hillA }
  static hillB { __hillB }
  static tib { __tib }
  static shadow { __shadow }
  static white { __white }
  // Second reusable colour, for calls that need two (gradients)
  static alpha2(c, a) {
    __tmp2.r = c.r
    __tmp2.g = c.g
    __tmp2.b = c.b
    __tmp2.a = U.clamp(a, 0, 255)
    return __tmp2
  }
  // Reusable colour with alpha (one at a time)
  static alpha(c, a) {
    __tmp.r = c.r
    __tmp.g = c.g
    __tmp.b = c.b
    __tmp.a = U.clamp(a, 0, 255)
    return __tmp
  }
}

// ---------------------------------------------------------------- renderer

class R {
  static init() {
    __a = Vector3.new(0, 0, 0)
    __b = Vector3.new(0, 0, 0)
    __up = Vector3.new(0, 1, 0)
    __c = Vector3.new(0, 0, 0)
    __zAxis = Vector3.new(0, 0, 1)
    __v2a = Vector2.new(0, 0)
    __v2b = Vector2.new(0, 0)
    __rec = Rectangle.new(0, 0, 0, 0)
    __cx = 0
    __cy = 3
    __cz = 6
  }
  static setCam(x, y, z) {
    __cx = x
    __cy = y
    __cz = z
  }
  static a(x, y, z) {
    __a.x = x
    __a.y = y
    __a.z = z
    return __a
  }
  static b(x, y, z) {
    __b.x = x
    __b.y = y
    __b.z = z
    return __b
  }
  static c(x, y, z) {
    __c.x = x
    __c.y = y
    __c.z = z
    return __c
  }
  static v2a(x, y) {
    __v2a.x = x
    __v2a.y = y
    return __v2a
  }
  static v2b(x, y) {
    __v2b.x = x
    __v2b.y = y
    return __v2b
  }
  static rec(x, y, w, h) {
    __rec.x = x
    __rec.y = y
    __rec.width = w
    __rec.height = h
    return __rec
  }
  static lvl(z) {
    var l = ((-z - FOG_START) / FOG_RANGE * (FOG_LEVELS - 1)).floor
    return l < 0 ? 0 : (l > FOG_LEVELS - 1 ? FOG_LEVELS - 1 : l)
  }

  // Box with faked lighting: lit top, mid front (+z), darker sides.
  // The faces are separate slabs that never share a plane (no z-fighting).
  static box(x, y, z, w, h, d, s, l, ink) {
    var t = 0.04
    Raylib.drawCube(R.a(x, y - t / 2, z - t / 2), w, h - t, d - t, s.side(l))
    Raylib.drawCube(R.a(x, y - t / 2, z + d / 2 - t / 2), w, h - t, t, s.front(l))
    Raylib.drawCube(R.a(x, y + h / 2 - t / 2, z), w, t, d, s.top(l))
    if (ink) Raylib.drawCubeWires(R.a(x, y, z), w + 0.02, h + 0.02, d + 0.02, P.ink.front(l))
  }
  // Box whose top is never seen (tall things): side + front only.
  static wall(x, y, z, w, h, d, s, l, ink) {
    var t = 0.05
    Raylib.drawCube(R.a(x, y, z - t / 2), w, h, d - t, s.side(l))
    Raylib.drawCube(R.a(x, y, z + d / 2 - t / 2), w, h, t, s.front(l))
    if (ink) Raylib.drawCubeWires(R.a(x, y, z), w + 0.03, h + 0.03, d + 0.03, P.ink.front(l))
  }
  static flat(x, y, z, w, h, d, c) { Raylib.drawCube(R.a(x, y, z), w, h, d, c) }

  // Sphere with an ink rim: a slightly larger dark copy pushed away from the camera.
  static ball(x, y, z, r, s, l, ink, rings, slices) {
    if (ink) {
      var dx = x - __cx
      var dy = y - __cy
      var dz = z - __cz
      var k = r * 0.3 / (dx * dx + dy * dy + dz * dz).sqrt
      Raylib.drawSphereEx(R.a(x + dx * k, y + dy * k, z + dz * k), r * 1.1 + 0.012, rings, slices, P.ink.front(l))
    }
    Raylib.drawSphereEx(R.a(x, y, z), r, rings, slices, s.front(l))
  }
  static rod(x1, y1, z1, x2, y2, z2, r, s, l, ink, sides) {
    if (ink) {
      var dx = (x1 + x2) / 2 - __cx
      var dy = (y1 + y2) / 2 - __cy
      var dz = (z1 + z2) / 2 - __cz
      var k = (0.02 + r * 0.3) / (dx * dx + dy * dy + dz * dz).sqrt
      Raylib.drawCylinderEx(R.a(x1 + dx * k, y1 + dy * k, z1 + dz * k), R.b(x2 + dx * k, y2 + dy * k, z2 + dz * k), r + 0.018, r + 0.018, sides, P.ink.front(l))
    }
    Raylib.drawCylinderEx(R.a(x1, y1, z1), R.b(x2, y2, z2), r, r, sides, s.front(l))
  }
  static line(x1, y1, z1, x2, y2, z2, c) { Raylib.drawLine3D(R.a(x1, y1, z1), R.b(x2, y2, z2), c) }
  static ring(x, y, z, r, c) { Raylib.drawCircle3D(R.a(x, y, z), r, __zAxis, 0, c) }
  static flatRing(x, y, z, r, c) { Raylib.drawCircle3D(R.a(x, y, z), r, R.b(1, 0, 0), 90, c) }
}

// ---------------------------------------------------------------- models

// raylib draws models unlit, so their painted shading and ink outlines are
// baked into vertex colours in Blender. This small shader fades them into the
// same parchment haze as the generated street (GLSL 100 for WebGL1, with a
// GLSL 330 version for desktop OpenGL).
var FOG_VS_100 = "#version 100\nattribute vec3 vertexPosition;\nattribute vec4 vertexColor;\nuniform mat4 mvp;\nuniform mat4 matModel;\nvarying vec4 fragColor;\nvarying float depth;\nvoid main() {\n  depth = (matModel * vec4(vertexPosition, 1.0)).z;\n  fragColor = vertexColor;\n  gl_Position = mvp * vec4(vertexPosition, 1.0);\n}\n"
var FOG_FS_100 = "#version 100\nprecision mediump float;\nvarying vec4 fragColor;\nvarying float depth;\nuniform vec4 colDiffuse;\nuniform vec3 fogColor;\nvoid main() {\n  float f = clamp((-depth - 18.0) / 100.0, 0.0, 1.0) * 0.92;\n  vec4 c = fragColor * colDiffuse;\n  gl_FragColor = vec4(mix(c.rgb, fogColor, f), c.a);\n}\n"
var FOG_VS_330 = "#version 330\nin vec3 vertexPosition;\nin vec4 vertexColor;\nuniform mat4 mvp;\nuniform mat4 matModel;\nout vec4 fragColor;\nout float depth;\nvoid main() {\n  depth = (matModel * vec4(vertexPosition, 1.0)).z;\n  fragColor = vertexColor;\n  gl_Position = mvp * vec4(vertexPosition, 1.0);\n}\n"
var FOG_FS_330 = "#version 330\nin vec4 fragColor;\nin float depth;\nuniform vec4 colDiffuse;\nuniform vec3 fogColor;\nout vec4 finalColor;\nvoid main() {\n  float f = clamp((-depth - 18.0) / 100.0, 0.0, 1.0) * 0.92;\n  vec4 c = fragColor * colDiffuse;\n  finalColor = vec4(mix(c.rgb, fogColor, f), c.a);\n}\n"

class Assets {
  static load() {
    __shader = Assets.fogShader()
    __selam = Assets.model("selam")
    __coin = Assets.model("coin")
    __cart = Assets.model("cart")
    __banner = Assets.model("banner")
    __bus = Assets.model("minibus")
    __jebena = Assets.model("jebena")
    __shieldOrb = Assets.model("shield")
    __clips = {}
    var anims = Raylib.loadModelAnimations("assets/selam.glb")
    if (anims != null) {
      for (a in anims) __clips[a.name] = a
    }
    __ok = __selam.meshCount > 0 && __bus.meshCount > 0 && __clips.containsKey("run")
  }
  static model(name) {
    var m = Raylib.loadModel("assets/%(name).glb")
    if (__shader != null && m.meshCount > 0) Raylib.setModelShader(m, __shader)
    return m
  }
  static fogShader() {
    var sh = Raylib.loadShaderFromMemory(FOG_VS_100, FOG_FS_100)
    var loc = Raylib.getShaderLocation(sh, "fogColor")
    if (loc < 0) {
      sh = Raylib.loadShaderFromMemory(FOG_VS_330, FOG_FS_330)
      loc = Raylib.getShaderLocation(sh, "fogColor")
    }
    if (loc < 0) return null
    Raylib.setShaderValue(sh, loc, [HAZE[0] / 255, HAZE[1] / 255, HAZE[2] / 255], ShaderUniformDataType.SHADER_UNIFORM_VEC3)
    return sh
  }
  static ok { __ok }
  static selam { __selam }
  static coin { __coin }
  static cart { __cart }
  static banner { __banner }
  static bus { __bus }
  static jebena { __jebena }
  static shieldOrb { __shieldOrb }
  static clip(name) { __clips[name] }
  // frame for a looping clip, from a 0..1 progress
  static loop(clip, t) { (t % 1) * (clip.keyframeCount - 1) }
}

// ---------------------------------------------------------------- world entities

class Obstacle {
  construct new() {
    _active = false
    _kind = 0
    _x = 0
    _z = 0
    _hit = false
  }
  active { _active }
  active=(v) { _active = v }
  kind { _kind }
  x { _x }
  z { _z }
  z=(v) { _z = v }
  hit { _hit }
  hit=(v) { _hit = v }
  spawn(kind, x, z) {
    _active = true
    _kind = kind
    _x = x
    _z = z
    _hit = false
  }
  halfW { _kind == BUS ? 0.98 : (_kind == LOW ? 0.9 : 1.0) }
  halfD { _kind == BUS ? 2.2 : (_kind == LOW ? 0.5 : 0.25) }
  y0 { _kind == HIGH ? 1.32 : 0 }
  y1 { _kind == BUS ? 2.3 : (_kind == LOW ? 0.78 : 1.9) }

  draw() {
    var m = _kind == LOW ? Assets.cart : (_kind == HIGH ? Assets.banner : Assets.bus)
    Raylib.drawModel(m, R.a(_x, 0, _z), 1, C2.white)
  }
}

class Pickup {
  construct new() {
    _active = false
    _kind = COIN
    _x = 0
    _y = 0
    _z = 0
    _seed = 0
  }
  active { _active }
  active=(v) { _active = v }
  kind { _kind }
  x { _x }
  y { _y }
  z { _z }
  x=(v) { _x = v }
  y=(v) { _y = v }
  z=(v) { _z = v }
  spawn(kind, x, y, z) {
    _active = true
    _kind = kind
    _x = x
    _y = y
    _z = z
    _seed = U.rand * 6
  }
  draw(t) {
    var l = R.lvl(_z)
    var bob = (t * 4 + _seed).sin * 0.08
    var y = _y + bob
    if (_kind == COIN) {
      Raylib.drawModelEx(Assets.coin, R.a(_x, y, _z), R.c(0, 1, 0), (t * 230 + _seed * 60) % 360, R.b(1, 1, 1), C2.white)
    } else if (_kind == MAGNET) {
      y = y + 0.2
      Raylib.drawModelEx(Assets.jebena, R.a(_x, y, _z), R.c(0, 1, 0), (t * 90) % 360, R.b(0.8, 0.8, 0.8), C2.white)
      R.ring(_x, y + 0.08, _z, 0.46 + (t * 6).sin * 0.04, P.gold.front(l))
      R.flatRing(_x, y - 0.2, _z, 0.48, P.gold.front(l))
    } else {
      y = y + 0.2
      Raylib.drawModelEx(Assets.shieldOrb, R.a(_x, y, _z), R.c(0, 1, 0), (t * 120) % 360, R.b(1, 1, 1), C2.white)
      R.ring(_x, y, _z, 0.4, P.gold.front(l))
      R.ring(_x, y, _z, 0.44, P.red.front(l))
      R.flatRing(_x, y, _z, 0.42 + (t * 5).sin * 0.05, P.gold.front(l))
    }
  }
}

class Building {
  construct new(side) {
    _side = side
    _z0 = 0
    _len = 6
    _h = 6
  }
  z0 { _z0 }
  len { _len }
  far { _z0 - _len }
  move(d) { _z0 = _z0 + d }
  // Build a new random shop/block whose near end is at z0
  reset(z0) {
    _z0 = z0
    _tall = U.rand < 0.3
    _len = U.range(5, 10)
    _h = _tall ? U.range(12, 24) : U.range(4, 8.5)
    _shade = _tall ? P.tall[U.int(0, 2)] : P.paint[U.int(0, 6)]
    _sign = P.signs[U.int(0, 4)]
    _floors = ((_h - 3.4) / 2.7).floor.min(3)
    if (_floors < 0) _floors = 0
    _cols = (_len / 1.7).floor.max(2).min(5)
    _wares = [U.range(-0.4, 0.4), U.range(-0.4, 0.4), U.range(-0.4, 0.4)]
    _wareShade = [P.produce[U.int(0, 2)], P.signs[U.int(0, 4)], P.produce[U.int(0, 2)]]
  }
  draw() {
    var cz = _z0 - _len / 2
    if (cz - _len / 2 > 12) return
    var l = R.lvl(cz)
    var near = l < 7
    var sx = _side
    var face = sx * 7.0
    var len = _len - 0.3
    R.wall(sx * 11, _h / 2, cz, 8, _h, len, _shade, l, l < 12)
    if (!_tall) R.box(sx * 11, _h + 0.12, cz, 8.4, 0.24, _len + 0.1, P.tin, l, near)
    // shop front: sign board, dark doorway, goods
    R.wall(face - sx * 0.07, 2.55, cz, 0.1, 0.55, len - 1.3, _sign, l, near)
    R.flat(face - sx * 0.04, 1.15, cz, 0.06, 1.7, len - 1.3, P.shop.side(l))
    if (l < 9) {
      for (k in 0..2) {
        R.flat(face - sx * 0.12, 0.6 + k * 0.5, cz + _wares[k] * (len - 2), 0.15, 0.3, 0.6, _wareShade[k].side(l))
      }
    }
    // windows
    var glass = _tall ? P.winGlass : P.winDark
    var cw = len / _cols
    for (f in 0..._floors) {
      var wy = 4.3 + f * 2.7
      if (wy + 0.7 > _h) break
      if (l >= 9) {
        R.flat(face - sx * 0.04, wy, cz, 0.06, 1.25, len - 0.6, glass.side(l))
        continue
      }
      for (k in 0..._cols) {
        var wz = _z0 - 0.15 - (k + 0.5) * cw
        if (l < 4) {
          R.wall(face - sx * 0.04, wy, wz, 0.06, 1.25, cw * 0.5, glass, l, true)
        } else {
          R.flat(face - sx * 0.04, wy, wz, 0.06, 1.25, cw * 0.5, glass.side(l))
        }
      }
    }
  }
}

// ---------------------------------------------------------------- game

class Game {
  construct new() {
    _camera = Camera3D.new(Vector3.new(0, 2.7, 5.4), Vector3.new(0, 1.1, -8), Vector3.new(0, 1, 0), 60, CameraProjection.CAMERA_PERSPECTIVE)
    _camPos = Vector3.new(0, 0, 0)
    _camTarget = Vector3.new(0, 0, 0)

    _obstacles = []
    for (i in 0...36) _obstacles.add(Obstacle.new())
    _pickups = []
    for (i in 0...72) _pickups.add(Pickup.new())

    _left = []
    _right = []
    _sides = [_left, _right]
    var z = 14
    for (i in 0...16) {
      var b = Building.new(-1)
      b.reset(z)
      z = b.far
      _left.add(b)
    }
    z = 14
    for (i in 0...16) {
      var b = Building.new(1)
      b.reset(z)
      z = b.far
      _right.add(b)
    }

    // particles (parallel lists, ring buffer)
    _np = 90
    _pi = 0
    _px = List.filled(_np, 0)
    _py = List.filled(_np, 0)
    _pz = List.filled(_np, 0)
    _pvx = List.filled(_np, 0)
    _pvy = List.filled(_np, 0)
    _pvz = List.filled(_np, 0)
    _plife = List.filled(_np, 0)
    _pmax = List.filled(_np, 1)
    _psize = List.filled(_np, 0.1)
    _pcol = List.filled(_np, null)

    // sparkle rings
    _rx = List.filled(6, 0)
    _ry = List.filled(6, 0)
    _rz = List.filled(6, 0)
    _rt = List.filled(6, 1)
    _ri = 0

    // text popups
    _popText = List.filled(8, "")
    _popX = List.filled(8, 0)
    _popY = List.filled(8, 0)
    _popT = List.filled(8, 1)
    _popI = 0

    // speed lines
    _slAng = []
    _slD = []
    for (i in 0...18) {
      _slAng.add(U.rand * Num.pi * 2)
      _slD.add(U.rand)
    }

    _best = 0
    _frameStart = 0
    _showFps = false
    _time = 0
    _state = "title"
    _transition = 0
    reset()
    _speed = 5
  }

  reset() {
    for (o in _obstacles) o.active = false
    for (p in _pickups) p.active = false
    for (i in 0..._np) _plife[i] = 0
    _lane = 1
    _prevLane = 1
    _x = 0
    _y = 0
    _vy = 0
    _grounded = true
    _slide = 0
    _dust = 0
    _jumpBuffer = 0
    _crouch = 0
    _air = 0
    _lean = 0
    _squash = 0
    _phase = 0
    _dist = 0
    _coins = 0
    _coinScore = 0
    _combo = 0
    _comboTimer = 0
    _mult = 1
    _score = 0
    _scorePop = 0
    _speed = BASE_SPEED
    _stumble = 0
    _magnet = 0
    _shield = 0
    _invuln = 0
    _trauma = 0
    _fovKick = 0
    _flash = 0
    _flashColor = C2.gold
    _nextRowZ = -55
    _rowsSincePower = 0
    _nextMilestone = 500
    _banner = ""
    _bannerT = 9
    _dieT = 0
    _newBest = false
  }

  // -------------------------------------------------------------- spawning

  obstacle(kind, lane, z) {
    for (o in _obstacles) {
      if (!o.active) {
        o.spawn(kind, LANES[lane], z)
        return
      }
    }
  }
  pickup(kind, x, y, z) {
    for (p in _pickups) {
      if (!p.active) {
        p.spawn(kind, x, y, z)
        return
      }
    }
  }

  spawnRow(z) {
    var kinds = [-1, -1, -1]
    var r = U.rand
    if (_dist < 220) {
      kinds[U.int(0, 2)] = U.int(0, 2)
    } else if (r < 0.26) {
      var free = U.int(0, 2)
      for (i in 0..2) if (i != free) kinds[i] = BUS
    } else if (r < 0.42) {
      var k = U.int(0, 1)
      for (i in 0..2) kinds[i] = k
    } else if (r < 0.74) {
      var order = [BUS, LOW, HIGH]
      if (U.rand < 0.4) order[U.int(1, 2)] = -1
      for (i in 0..2) {
        var j = U.int(i, 2)
        var t = order[i]
        order[i] = order[j]
        order[j] = t
      }
      kinds = order
    } else {
      kinds[U.int(0, 2)] = U.int(0, 2)
      if (U.rand < 0.5) kinds[U.int(0, 2)] = U.int(0, 1)
    }
    for (i in 0..2) if (kinds[i] >= 0) obstacle(kinds[i], i, z)

    // coins in a lane that is not blocked by a bus
    var lanes = []
    for (i in 0..2) if (kinds[i] != BUS) lanes.add(i)
    if (lanes.count > 0 && U.rand < 0.85) {
      var lane = lanes[U.int(0, lanes.count - 1)]
      var x = LANES[lane]
      for (k in 0...7) {
        var cz = z + 9 - k * 1.8
        var y = 0.9
        if (kinds[lane] == LOW) {
          var t = (cz - z) / 4.6
          y = 0.9 + (1.6 * (1 - t * t)).max(0)
        } else if (kinds[lane] == HIGH) {
          y = 0.55
        }
        pickup(COIN, x, y, cz)
      }
    }

    // occasional power-up in an empty lane
    _rowsSincePower = _rowsSincePower + 1
    if (_rowsSincePower > 9 && U.rand < 0.35) {
      var empty = []
      for (i in 0..2) if (kinds[i] < 0) empty.add(i)
      if (empty.count > 0) {
        var lane = empty[U.int(0, empty.count - 1)]
        pickup(U.rand < 0.5 ? MAGNET : SHIELD, LANES[lane], 0.9, z - 3)
        _rowsSincePower = 0
      }
    }
  }

  // -------------------------------------------------------------- effects

  particle(x, y, z, vx, vy, vz, life, size, col) {
    var i = _pi
    _pi = (_pi + 1) % _np
    _px[i] = x
    _py[i] = y
    _pz[i] = z
    _pvx[i] = vx
    _pvy[i] = vy
    _pvz[i] = vz
    _plife[i] = life
    _pmax[i] = life
    _psize[i] = size
    _pcol[i] = col
  }
  burst(x, y, z, n, speed, shade) {
    for (k in 0...n) {
      var a = U.rand * Num.pi * 2
      var up = U.range(0.3, 1.0)
      particle(x, y, z, a.cos * speed * U.range(0.4, 1), up * speed, a.sin * speed * U.range(0.4, 1) + 2, U.range(0.35, 0.7), U.range(0.06, 0.13), shade.front(0))
    }
  }
  sparkle(x, y, z) {
    _rx[_ri] = x
    _ry[_ri] = y
    _rz[_ri] = z
    _rt[_ri] = 0
    _ri = (_ri + 1) % 6
  }
  popup(text, x, y, z) {
    var s = Raylib.getWorldToScreen(R.a(x, y, z), _camera)
    _popText[_popI] = text
    _popX[_popI] = s.x
    _popY[_popI] = s.y
    _popT[_popI] = 0
    _popI = (_popI + 1) % 8
  }
  banner(text) {
    _banner = text
    _bannerT = 0
  }
  shake(t) { _trauma = (_trauma + t).min(1) }

  // -------------------------------------------------------------- update

  update(dt) {
    _frameStart = Raylib.getTime()
    _time = _time + dt
    if (Raylib.isKeyPressed(KeyCode.KEY_F)) _showFps = !_showFps
    var start = Raylib.isKeyPressed(KeyCode.KEY_ENTER) || Raylib.isKeyPressed(KeyCode.KEY_SPACE)

    if (_state == "title") {
      _speed = 5
      _phase = _phase + dt * 5
      scroll(dt)
      if (start) {
        _state = "intro"
        _transition = 0
      }
    } else if (_state == "intro") {
      _transition = _transition + dt / 1.1
      _speed = U.lerp(5, BASE_SPEED, U.easeInOut(_transition.min(1)))
      _phase = _phase + dt * _speed * 0.5
      scroll(dt)
      if (_transition >= 1) {
        _transition = 1
        _state = "play"
        banner("GO!")
      }
    } else if (_state == "play") {
      play(dt)
    } else if (_state == "dying") {
      _dieT = _dieT + dt
      _speed = U.approach(_speed, 0, 3, dt)
      scroll(dt)
      if (_dieT > 1.1) {
        _state = "over"
        _dieT = 0
      }
    } else if (_state == "over") {
      _dieT = _dieT + dt
      if (start && _dieT > 0.4) {
        reset()
        _state = "play"
        banner("GO!")
      }
    }

    // effects that always run
    for (i in 0..._np) {
      if (_plife[i] > 0) {
        _plife[i] = _plife[i] - dt
        _pvy[i] = _pvy[i] - 14 * dt
        _px[i] = _px[i] + _pvx[i] * dt
        _py[i] = _py[i] + _pvy[i] * dt
        _pz[i] = _pz[i] + _pvz[i] * dt
        if (_py[i] < 0.03) {
          _py[i] = 0.03
          _pvy[i] = -_pvy[i] * 0.4
        }
      }
    }
    for (i in 0...6) _rt[i] = _rt[i] + dt * 2.6
    for (i in 0...8) _popT[i] = _popT[i] + dt
    _bannerT = _bannerT + dt
    _trauma = (_trauma - dt * 1.4).max(0)
    _flash = (_flash - dt * 3).max(0)
    _fovKick = U.approach(_fovKick, 0, 6, dt)
    _scorePop = (_scorePop - dt * 4).max(0)
    _squash = (_squash - dt * 5.5).max(0)
  }

  // Move the world towards the camera
  scroll(dt) {
    var d = _speed * dt
    if (d > 0) _dist = _dist + d
    for (o in _obstacles) {
      if (o.active) {
        o.z = o.z + d
        if (o.z > 12) o.active = false
      }
    }
    for (p in _pickups) {
      if (p.active) {
        p.z = p.z + d
        if (p.z > 8) p.active = false
      }
    }
    for (side in _sides) {
      var farthest = 0
      for (b in side) {
        b.move(d)
        if (b.far < farthest) farthest = b.far
      }
      for (b in side) {
        if (b.far > 14) {
          b.reset(farthest)
          farthest = b.far
        }
      }
    }
    for (i in 0..._np) _pz[i] = _pz[i] + d * (_plife[i] > 0 ? 1 : 0)
    for (i in 0...6) _rz[i] = _rz[i] + d
  }

  play(dt) {
    // ---- input
    var left = Raylib.isKeyPressed(KeyCode.KEY_LEFT) || Raylib.isKeyPressed(KeyCode.KEY_A)
    var right = Raylib.isKeyPressed(KeyCode.KEY_RIGHT) || Raylib.isKeyPressed(KeyCode.KEY_D)
    var up = Raylib.isKeyPressed(KeyCode.KEY_UP) || Raylib.isKeyPressed(KeyCode.KEY_W) || Raylib.isKeyPressed(KeyCode.KEY_SPACE)
    var down = Raylib.isKeyPressed(KeyCode.KEY_DOWN) || Raylib.isKeyPressed(KeyCode.KEY_S)
    if (left && _lane > 0) {
      _prevLane = _lane
      _lane = _lane - 1
    }
    if (right && _lane < 2) {
      _prevLane = _lane
      _lane = _lane + 1
    }
    if (up) _jumpBuffer = 0.16
    if (down) {
      if (_grounded) {
        _slide = 0.62
      } else {
        _vy = -20
        _slide = 0.62
      }
    }
    _jumpBuffer = _jumpBuffer - dt
    if (_jumpBuffer > 0 && _grounded) {
      _vy = JUMP_V
      _grounded = false
      _slide = 0
      _jumpBuffer = 0
      burst(_x, 0.1, 0.2, 5, 2.5, P.walk)
    }

    // ---- speed and movement
    _stumble = (_stumble - dt).max(0)
    var target = (BASE_SPEED + _dist * 0.0105).min(MAX_SPEED)
    if (_stumble > 0) target = target * 0.6
    _speed = U.approach(_speed, target, 3, dt)
    _phase = _phase + dt * _speed * 0.5

    var tx = LANES[_lane]
    var oldX = _x
    _x = U.approach(_x, tx, 15, dt)
    _lean = U.approach(_lean, U.clamp((_x - oldX) / dt * 0.12, -1.2, 1.2), 18, dt)

    if (!_grounded) {
      _vy = _vy - GRAVITY * dt
      _y = _y + _vy * dt
      if (_y <= 0) {
        _y = 0
        _vy = 0
        _grounded = true
        _squash = 1
        burst(_x, 0.05, 0.2, 6, 2.2, P.walk)
      }
    }
    _slide = (_slide - dt).max(0)
    _crouch = U.approach(_crouch, (_slide > 0 && _grounded) ? 1 : 0, 18, dt)
    if (_crouch > 0.6) {
      _dust = _dust + dt
      if (_dust > 0.03) {
        _dust = 0
        particle(_x + U.range(-0.3, 0.3), 0.08, -0.4, U.range(-1.5, 1.5), U.range(1, 2.5), U.range(2, 5), 0.35, U.range(0.06, 0.11), P.walk.front(0))
      }
    }
    _air = U.approach(_air, _grounded ? 0 : 1, 14, dt)

    // ---- timers
    _magnet = (_magnet - dt).max(0)
    _shield = (_shield - dt).max(0)
    _invuln = (_invuln - dt).max(0)
    _comboTimer = _comboTimer - dt
    if (_comboTimer <= 0 && _combo > 0) {
      _combo = 0
      _mult = 1
    }

    scroll(dt)

    // ---- spawning
    _nextRowZ = _nextRowZ + _speed * dt
    while (_nextRowZ > SPAWN_Z) {
      spawnRow(_nextRowZ)
      _nextRowZ = _nextRowZ - (15 + _speed * 0.5)
    }

    // ---- milestones
    if (_dist >= _nextMilestone) {
      banner("%(_nextMilestone) m!")
      _nextMilestone = _nextMilestone + 500
      _flash = 0.5
      _flashColor = C2.gold
    }

    _score = (_dist + _coinScore).floor
    collide()
    collect(dt)
    _score = (_dist + _coinScore).floor
  }

  collide() {
    var h = _crouch > 0.5 ? 0.95 : 1.75
    var y0 = _y
    var y1 = _y + h
    for (o in _obstacles) {
      if (!o.active || o.hit) continue
      if ((o.z).abs > o.halfD + 0.3) continue
      if ((o.x - _x).abs > o.halfW + 0.28) continue
      if (y1 < o.y0 || y0 > o.y1) continue
      // side swipe into a bus while changing lanes: bounce back
      if (o.kind == BUS && (o.x - _x).abs > 0.75 && o.z < o.halfD - 0.2) {
        var back = _prevLane
        _prevLane = _lane
        _lane = back
        _stumble = 0.5
        _combo = 0
        _mult = 1
        shake(0.45)
        burst(_x, 1.0, 0, 8, 3, P.busBlue)
        continue
      }
      if (_invuln > 0) continue
      if (_shield > 0) {
        _shield = 0
        _invuln = 1.0
        o.hit = true
        o.active = false
        shake(0.5)
        _flash = 0.7
        _flashColor = C2.blue
        burst(o.x, 1.0, o.z, 24, 6, o.kind == BUS ? P.busBlue : (o.kind == LOW ? P.wood : P.red))
        burst(_x, 1.2, 0, 10, 4, P.gold)
        banner("SHIELD SAVED YOU!")
        continue
      }
      crash()
      return
    }
  }

  crash() {
    _state = "dying"
    _dieT = 0
    // knocked back: the street recoils a little, then settles
    _speed = -4
    shake(1)
    _flash = 1
    _flashColor = C2.red
    _fovKick = -6
    burst(_x, 1.0, 0, 26, 6, P.white)
    burst(_x, 1.4, 0, 14, 5, P.gold)
    burst(_x, 0.6, 0, 10, 4, P.blue)
    if (_score > _best) {
      _best = _score
      _newBest = true
    }
  }

  collect(dt) {
    for (p in _pickups) {
      if (!p.active) continue
      // magnet pulls coins in
      if (_magnet > 0 && p.kind == COIN && p.z > -14 && p.z < 3) {
        p.x = U.approach(p.x, _x, 9, dt)
        p.y = U.approach(p.y, _y + 1.0, 9, dt)
        p.z = U.approach(p.z, 0, 7, dt)
      }
      if (p.z.abs > 0.9) continue
      if ((p.x - _x).abs > 0.75) continue
      var cy = _y + (_crouch > 0.5 ? 0.5 : 0.9)
      if ((p.y - cy).abs > 1.0) continue
      p.active = false
      if (p.kind == COIN) {
        _coins = _coins + 1
        _combo = _combo + 1
        _comboTimer = 1.1
        var newMult = (1 + (_combo / 8).floor).min(5)
        if (newMult > _mult) banner("COMBO x%(newMult)")
        _mult = newMult
        _coinScore = _coinScore + 10 * _mult
        _scorePop = 1
        _fovKick = _fovKick + 0.6
        burst(p.x, p.y, p.z, 6, 3, P.gold)
        sparkle(p.x, p.y, p.z)
        popup("+%(10 * _mult)", p.x, p.y + 0.3, p.z)
      } else if (p.kind == MAGNET) {
        _magnet = 8
        banner("BUNA MAGNET!")
        _flash = 0.6
        _flashColor = C2.gold
        burst(p.x, p.y, p.z, 16, 4, P.clay)
        sparkle(p.x, p.y, p.z)
      } else {
        _shield = 10
        banner("SHIELD!")
        _flash = 0.6
        _flashColor = C2.blue
        burst(p.x, p.y, p.z, 16, 4, P.blue)
        sparkle(p.x, p.y, p.z)
      }
    }
  }

  // -------------------------------------------------------------- camera

  updateCamera() {
    var speedN = U.clamp((_speed - BASE_SPEED) / (MAX_SPEED - BASE_SPEED), 0, 1)
    // chase camera
    var cpx = _x * 0.55
    var cpy = 2.7 + _y * 0.35
    var cpz = 5.4
    var ctx = _x * 0.75
    var cty = 1.1 + _y * 0.45
    var ctz = -8
    var fov = 58 + speedN * 14 + _fovKick
    // title camera: in front of Selam, the street behind her
    var t = 0
    if (_state == "title") t = 1
    if (_state == "intro") t = 1 - U.easeInOut(_transition)
    if (t > 0) {
      var tpx = 0.2
      var tpy = 1.45
      var tpz = 4.4
      var ttx = -1.05
      var tty = 1.05
      var ttz = 0
      cpx = U.lerp(cpx, tpx, t)
      cpy = U.lerp(cpy, tpy, t)
      cpz = U.lerp(cpz, tpz, t)
      ctx = U.lerp(ctx, ttx, t)
      cty = U.lerp(cty, tty, t)
      ctz = U.lerp(ctz, ttz, t)
      fov = U.lerp(fov, 46, t)
    }
    var s = _trauma * _trauma
    cpx = cpx + (U.rand - 0.5) * s * 0.7
    cpy = cpy + (U.rand - 0.5) * s * 0.5
    ctx = ctx + (U.rand - 0.5) * s * 0.4
    _camPos.x = cpx
    _camPos.y = cpy
    _camPos.z = cpz
    _camTarget.x = ctx
    _camTarget.y = cty
    _camTarget.z = ctz
    _camera.position = _camPos
    _camera.target = _camTarget
    _camera.fovy = fov
    R.setCam(cpx, cpy, cpz)
  }

  // -------------------------------------------------------------- drawing

  drawSky() {
    var hp = Raylib.getWorldToScreen(R.a(_camPos.x, 0, -600), _camera)
    var hy = U.clamp(hp.y, 40, H)
    Raylib.drawRectangleGradientV(0, 0, W, hy.floor + 2, C2.skyTop, C2.skyLow)
    Raylib.drawCircle(W * 0.6, hy - 95, 40, C2.sun)
    Raylib.drawCircle(W * 0.6, hy - 95, 46, C2.alpha(C2.sun, 70))
    // Entoto hills
    Raylib.drawCircle(W * 0.18, hy + 70, 120, C2.hillA)
    Raylib.drawCircle(W * 0.45, hy + 95, 130, C2.hillB)
    Raylib.drawCircle(W * 0.78, hy + 80, 125, C2.hillA)
    Raylib.drawCircle(W * 1.0, hy + 90, 120, C2.hillB)
    Raylib.drawRectangle(0, hy.floor, W, H, C2.hillB)
  }

  drawGround() {
    // static strips in fog segments
    var z = 12
    while (z > -132) {
      var len = z > -40 ? 13 : 23
      var cz = z - len / 2
      var l = R.lvl(cz)
      R.flat(0, -0.05, cz, 7.2, 0.1, len, P.road.front(l))
      R.flat(-5.4, 0.07, cz, 3.0, 0.14, len, P.walk.top(l))
      R.flat(5.4, 0.07, cz, 3.0, 0.14, len, P.walk.top(l))
      R.flat(-3.75, 0.08, cz, 0.3, 0.2, len, P.curb.side(l))
      R.flat(3.75, 0.08, cz, 0.3, 0.2, len, P.curb.side(l))
      R.flat(-3.75, 0.19, cz, 0.3, 0.02, len, P.curb.top(l))
      R.flat(3.75, 0.19, cz, 0.3, 0.02, len, P.curb.top(l))
      R.flat(-3.4, 0.006, cz, 0.1, 0.02, len, P.line.front(l))
      R.flat(3.4, 0.006, cz, 0.1, 0.02, len, P.line.front(l))
      if (l < 10) {
        var ink = P.ink.front(l)
        R.line(-3.6, 0.2, z, -3.6, 0.2, z - len, ink)
        R.line(3.6, 0.2, z, 3.6, 0.2, z - len, ink)
        R.line(-3.9, 0.2, z, -3.9, 0.2, z - len, ink)
        R.line(3.9, 0.2, z, 3.9, 0.2, z - len, ink)
      }
      z = z - len
    }
    // scrolling lane dashes and paving seams
    var off = _dist % 5
    for (i in 0...26) {
      var dz = 10 - i * 5 + off
      var l = R.lvl(dz)
      R.flat(-1.15, 0.008, dz, 0.1, 0.02, 2.2, P.line.front(l))
      R.flat(1.15, 0.008, dz, 0.1, 0.02, 2.2, P.line.front(l))
    }
    var soff = _dist % 2
    for (i in 0...26) {
      var sz = 10 - i * 2 + soff
      var c = P.woodDark.front(R.lvl(sz))
      R.line(-6.9, 0.145, sz, -3.9, 0.145, sz, c)
      R.line(3.9, 0.145, sz, 6.9, 0.145, sz, c)
    }
  }

  drawStreetProps() {
    // lamps and jacaranda trees, recycled along the street
    for (i in 0...10) {
      var z = -130 + ((i * 14 + _dist) % 140)
      if (z > 10) continue
      var l = R.lvl(z)
      var ink = l < 9
      for (sx in SIDES) {
        R.rod(sx * 4.2, 0.1, z, sx * 4.2, 4.4, z, 0.07, P.pole, l, ink, 6)
        R.flat(sx * 3.75, 4.35, z, 0.9, 0.08, 0.08, P.pole.side(l))
        R.box(sx * 3.35, 4.25, z, 0.45, 0.12, 0.25, P.lamp, l, ink)
        var tz = z - 7
        R.rod(sx * 5.9, 0.1, tz, sx * 5.9, 2.0, tz, 0.11, P.trunk, l, ink, 6)
        R.ball(sx * 5.9, 2.6, tz, 0.95, P.leafA, l, ink, 6, 9)
        R.ball(sx * 5.7, 3.15, tz + 0.15, 0.68, P.leafB, l, ink, 6, 9)
        if (i % 3 == 0 && l < 10) {
          // mesob basket and a jebena by the shop
          var mx = sx * 6.3
          var mz = z - 3
          R.rod(mx, 0.14, mz, mx, 0.7, mz, 0.3, P.basket, l, ink, 10)
          R.ball(mx, 0.8, mz, 0.28, P.red, l, ink, 5, 8)
          Raylib.drawModelEx(Assets.jebena, R.a(mx - sx * 0.8, 0.32, mz + 1), R.c(0, 1, 0), sx * 60, R.b(0.7, 0.7, 0.7), C2.white)
        }
      }
    }
  }

  drawWorld() {
    drawGround()
    for (b in _left) b.draw()
    for (b in _right) b.draw()
    drawStreetProps()
    for (o in _obstacles) if (o.active && o.z > SPAWN_Z - 5) o.draw()
    for (p in _pickups) if (p.active) p.draw(_time)

    // particles
    for (i in 0..._np) {
      if (_plife[i] > 0) {
        var s = _psize[i] * (_plife[i] / _pmax[i]).sqrt
        R.flat(_px[i], _py[i], _pz[i], s, s, s, _pcol[i])
      }
    }
    // sparkle rings
    for (i in 0...6) {
      if (_rt[i] < 1) {
        var t = _rt[i]
        R.ring(_rx[i], _ry[i], _rz[i], 0.25 + t * 0.9, P.gold.front((t * 15).floor))
        R.ring(_rx[i], _ry[i], _rz[i], 0.15 + t * 0.6, P.goldHi.front((t * 15).floor))
      }
    }
  }

  // Poses Selam's skeleton for this frame and draws her.
  drawRunner() {
    // shadow on the road
    var sr = 0.36 * (1 - (_y / 3).min(0.6))
    Raylib.drawCylinder(R.a(_x, 0.004, 0), sr, sr, 0.008, 16, C2.shadow)

    var model = Assets.selam
    var run = Assets.clip("run")
    var runF = Assets.loop(run, _phase / (Num.pi * 2))
    var dying = _state == "dying" || _state == "over"
    var axisY = true
    var angle = 0
    if (_state == "title" || _state == "intro") {
      // waving at the camera, then turning round to run away from it
      var idle = Assets.clip("idle")
      var t = _state == "title" ? 0 : _transition
      var turn = U.easeInOut(U.clamp((t - 0.1) / 0.45, 0, 1))
      Raylib.updateModelAnimationEx(model, idle, Assets.loop(idle, _time * 0.75), run, runF, turn)
      angle = 180 * (1 - turn)
    } else if (dying) {
      var fall = Assets.clip("fall")
      var f = _state == "over" ? fall.keyframeCount - 1 : (_dieT * 60).min(fall.keyframeCount - 1)
      Raylib.updateModelAnimation(model, fall, f)
    } else {
      // run, blended into the jump tuck or the slide
      var other = _crouch >= _air ? Assets.clip("slide") : Assets.clip("jump")
      Raylib.updateModelAnimationEx(model, run, runF, other, 0, _crouch.max(_air).min(1))
      axisY = false
      angle = -_lean * 9
    }

    // blink while invulnerable
    var visible = !(_invuln > 0 && (_time * 20).floor % 2 == 0)
    if (visible) {
      var q = _squash
      var stretch = _grounded ? 0 : U.clamp(_vy / JUMP_V, 0, 1) * 0.1
      var sxz = 1 + q * 0.16
      var sy = 1 - q * 0.22 + stretch
      var axis = axisY ? R.c(0, 1, 0) : R.c(0, 0, 1)
      Raylib.drawModelEx(model, R.a(_x, _y, 0), axis, angle, R.b(sxz, sy, sxz), C2.white)
    }

    // shield rings
    if (_shield > 0 && !dying) {
      var a = _time * 3
      var r = 0.75 + (_time * 6).sin * 0.04
      var cy = _y + 0.95 - _crouch * 0.35
      R.ring(_x, cy, 0, r, P.gold.front(0))
      R.flatRing(_x, cy + a.sin * 0.4, 0, r * 0.9, P.blue.front(0))
      R.flatRing(_x, cy - a.sin * 0.4, 0, r * 0.9, P.red.front(0))
    }
    if (_magnet > 0 && !dying) {
      R.flatRing(_x, 0.05, 0, 0.8 + (_time * 8).sin * 0.1, P.gold.front(0))
    }
    // dizzy stars
    if (dying && _dieT > 0.2) {
      for (k in 0..2) {
        var a = _time * 4 + k * 2.1
        R.ball(_x + a.cos * 0.35, 0.75 + (a * 2).sin * 0.05, -0.4 + a.sin * 0.35, 0.06, P.gold, 0, true, 4, 6)
      }
    }
  }

  // -------------------------------------------------------------- 2D layer

  tibebStrip(x, y, w, h) {
    var n = (w / h).floor
    var cw = w / n
    for (i in 0...n) {
      Raylib.drawRectangle((x + i * cw).floor, y, (cw - 1).ceil, h, C2.tib[i % 4])
    }
  }
  panel(x, y, w, h) {
    Raylib.drawRectangleRounded(R.rec(x + 3, y + 3, w, h), 0.25, 6, C2.alpha(C2.ink, 90))
    Raylib.drawRectangleRounded(R.rec(x, y, w, h), 0.25, 6, C2.parch)
    Raylib.drawRectangleRoundedLinesEx(R.rec(x, y, w, h), 0.25, 6, 2, C2.ink)
  }
  text(s, x, y, size, col) { Raylib.drawText(s, x.floor, y.floor, size, col) }
  textC(s, cx, y, size, col) {
    var w = Raylib.measureText(s, size)
    Raylib.drawText(s, (cx - w / 2).floor, y.floor, size, col)
  }
  inkText(s, cx, y, size, col, shadow) {
    var w = Raylib.measureText(s, size)
    var x = (cx - w / 2).floor
    Raylib.drawText(s, x + 3, y.floor + 3, size, shadow)
    Raylib.drawText(s, x, y.floor, size, col)
  }
  coinIcon(x, y, r) {
    Raylib.drawCircle(x, y, r + 2, C2.ink)
    Raylib.drawCircle(x, y, r, C2.gold)
    Raylib.drawCircle(x, y, r * 0.55, C2.alpha(C2.parch, 200))
  }

  drawSpeedLines() {
    var speedN = U.clamp((_speed - 18) / (MAX_SPEED - 18), 0, 1)
    if (_state != "play" || speedN <= 0) return
    var cx = W / 2
    var cy = H * 0.42
    var col = C2.alpha(C2.ink, 30 + speedN * 70)
    for (i in 0...18) {
      _slD[i] = _slD[i] + Raylib.getFrameTime() * (1.4 + speedN * 2)
      if (_slD[i] > 1) {
        _slD[i] = 0
        _slAng[i] = U.rand * Num.pi * 2
      }
      var a = _slAng[i]
      var d0 = 250 + _slD[i] * 260
      var d1 = d0 + 40 + speedN * 70
      Raylib.drawLineEx(R.v2a(cx + a.cos * d0, cy + a.sin * d0 * 0.6), R.v2b(cx + a.cos * d1, cy + a.sin * d1 * 0.6), 2, col)
    }
  }

  drawHud() {
    // painted frame
    tibebStrip(0, 0, W, 5)
    tibebStrip(0, H - 5, W, 5)

    // coins + distance
    panel(12, 14, 150, 52)
    coinIcon(34, 32, 10)
    text("%(_coins)", 52, 22, 20, C2.ink)
    text("%(_dist.floor) m", 52, 44, 10, C2.red)

    // score with pop
    var pop = U.easeOutBack(1 - _scorePop) * 0 + _scorePop
    var size = (30 + pop * 10).floor
    var s = "%(_score)"
    var sw = Raylib.measureText(s, size)
    panel(W - 24 - sw.max(80) - 16, 14, sw.max(80) + 24, 52)
    Raylib.drawText(s, W - 24 - sw, (40 - size / 2).floor, size, _scorePop > 0.5 ? C2.red : C2.ink)
    Raylib.drawText("SCORE", W - 24 - sw.max(80) - 6, 18, 10, C2.red)

    // combo multiplier
    if (_mult > 1) {
      var wob = (_time * 10).sin * 2
      var cs = "x%(_mult)"
      panel(W - 96, 74, 72, 34)
      textC(cs, W - 60, 80 + wob, 20, C2.red)
      Raylib.drawRectangle(W - 90, 101, (60 * U.clamp(_comboTimer / 1.1, 0, 1)).floor, 3, C2.gold)
    }

    // power-ups
    var py = 74
    if (_magnet > 0) {
      panel(12, py, 150, 30)
      Raylib.drawCircle(28, py + 15, 8, C2.ink)
      text("BUNA MAGNET", 42, py + 6, 10, C2.ink)
      Raylib.drawRectangle(42, py + 19, (110 * _magnet / 8).floor, 5, C2.gold)
      py = py + 36
    }
    if (_shield > 0) {
      panel(12, py, 150, 30)
      Raylib.drawCircle(28, py + 15, 8, C2.blue)
      Raylib.drawCircleLines(28, py + 15, 8, C2.gold)
      text("SHIELD", 42, py + 6, 10, C2.ink)
      Raylib.drawRectangle(42, py + 19, (110 * _shield / 10).floor, 5, C2.blue)
    }

    // banner
    if (_bannerT < 1.6) {
      var t = U.clamp(_bannerT / 0.35, 0, 1)
      var y = U.lerp(-50, 120, U.easeOutBack(t))
      if (_bannerT > 1.2) y = U.lerp(120, -50, (_bannerT - 1.2) / 0.4)
      inkText(_banner, W / 2, y, 30, C2.red, C2.alpha(C2.ink, 160))
    }

    // popups
    for (i in 0...8) {
      var t = _popT[i]
      if (t < 0.7) {
        var a = 255 * (1 - t / 0.7)
        var y = _popY[i] - t * 60
        var s2 = t < 0.12 ? 30 : 20
        textC(_popText[i], _popX[i] + 1, y + 1, s2, C2.alpha(C2.ink, a))
        textC(_popText[i], _popX[i], y, s2, C2.alpha(C2.gold, a))
      }
    }
  }

  drawTitle() {
    var t = _state == "intro" ? U.easeInOut(_transition) : 0
    var ox = -t * 520
    var cx = 250 + ox
    // title plate
    panel(cx - 215, 34, 430, 118)
    tibebStrip(cx - 199, 134, 398, 8)
    inkText("AVENUE RUSH", cx, 48, 50, C2.ink, C2.red)
    textC("Selam's run through Addis Ababa", cx, 108, 10, C2.red)

    // how to play
    panel(cx - 160, 196, 320, 104)
    var ky = 210
    for (row in HOW_TO) {
      text(row[0], cx - 144, ky, 10, C2.red)
      text(row[1], cx - 40, ky, 10, C2.ink)
      ky = ky + 20
    }

    var pulse = ((_time * 3).sin * 0.5 + 0.5)
    panel(cx - 200, 330, 400, 42)
    textC("PRESS ENTER OR SPACE TO RUN", cx, 341, 20, C2.alpha(C2.ink, 140 + pulse * 115))
    if (_best > 0) textC("BEST  %(_best)", cx, 384, 20, C2.red)
  }

  drawGameOver() {
    var t = U.clamp(_dieT / 0.5, 0, 1)
    Raylib.drawRectangle(0, 0, W, H, C2.alpha(C2.ink, 110 * t))
    var y = U.lerp(-260, 70, U.easeOutBack(t))
    var x = W / 2 - 180
    panel(x, y, 360, 260)
    tibebStrip(x + 16, y + 14, 328, 8)
    inkText("AYZOSH!", W / 2, y + 32, 40, C2.red, C2.alpha(C2.ink, 200))
    textC("(don't worry - get up and run again)", W / 2, y + 76, 10, C2.ink)

    text("SCORE", x + 40, y + 104, 20, C2.ink)
    var s = "%(_score)"
    text(s, x + 320 - Raylib.measureText(s, 20), y + 104, 20, C2.ink)
    text("COINS", x + 40, y + 132, 20, C2.ink)
    s = "%(_coins)"
    text(s, x + 320 - Raylib.measureText(s, 20), y + 132, 20, C2.ink)
    text("DISTANCE", x + 40, y + 160, 20, C2.ink)
    s = "%(_dist.floor) m"
    text(s, x + 320 - Raylib.measureText(s, 20), y + 160, 20, C2.ink)
    text("BEST", x + 40, y + 188, 20, C2.red)
    s = "%(_best)"
    text(s, x + 320 - Raylib.measureText(s, 20), y + 188, 20, C2.red)

    if (_newBest && _dieT > 0.5) {
      var k = U.easeOutBack(U.clamp((_dieT - 0.5) / 0.3, 0, 1))
      var size = (20 * k).floor.max(1)
      var bx = x + 118
      var bby = y + 188
      Raylib.drawRectangle(bx - 6, bby - 4, (Raylib.measureText("NEW BEST!", size) + 12), size + 8, C2.gold)
      Raylib.drawRectangleLines(bx - 6, bby - 4, (Raylib.measureText("NEW BEST!", size) + 12), size + 8, C2.ink)
      text("NEW BEST!", bx, bby, size, C2.ink)
    }
    if (((_time * 2).floor % 2) == 0) textC("ENTER OR SPACE TO RUN AGAIN", W / 2, y + 226, 10, C2.red)
  }

  draw() {
    updateCamera()
    Raylib.beginDrawing()
    Raylib.clearBackground(C2.skyLow)
    drawSky()
    Raylib.beginMode3D(_camera)
    drawWorld()
    drawRunner()
    Raylib.endMode3D()

    drawSpeedLines()
    // warm painted vignette
    Raylib.drawRectangleGradientH(0, 0, 90, H, C2.alpha(C2.ink, 70), C2.alpha2(C2.ink, 0))
    Raylib.drawRectangleGradientH(W - 90, 0, 90, H, C2.alpha(C2.ink, 0), C2.alpha2(C2.ink, 70))

    if (_flash > 0) Raylib.drawRectangle(0, 0, W, H, C2.alpha(_flashColor, _flash * 110))

    if (_state == "title" || _state == "intro") {
      drawTitle()
    } else {
      drawHud()
      if (_state == "over") drawGameOver()
    }
    if (_showFps) {
      var ms = ((Raylib.getTime() - _frameStart) * 10000).floor / 10
      Raylib.drawRectangle(W - 150, H - 26, 144, 18, C2.alpha(C2.ink, 160))
      text("%(Raylib.getFPS()) FPS  work %(ms) ms", W - 146, H - 22, 10, C2.parch)
    }
    Raylib.endDrawing()
  }
}

Raylib.initWindow(W, H, "Avenue Rush")
Raylib.setTargetFPS(60)
P.init()
C2.init()
R.init()
Assets.load()

if (Assets.ok) {
  var game = Game.new()
  while (!Raylib.windowShouldClose()) {
    var dt = Raylib.getFrameTime().min(1 / 30)
    game.update(dt)
    game.draw()
  }
} else {
  // Natively, run it from examples/playground so assets/ is found.
  while (!Raylib.windowShouldClose()) {
    Raylib.beginDrawing()
    Raylib.clearBackground(C2.parch)
    Raylib.drawText("Avenue Rush needs its models in assets/", 40, 190, 20, C2.red)
    Raylib.drawText("(assets/selam.glb and friends, made in examples/playground/art)", 40, 220, 10, C2.ink)
    Raylib.endDrawing()
  }
}

Raylib.closeWindow()
