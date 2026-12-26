//! `zig build test`. Runs Wren scripts against the real bindings, without a
//! window. Importing a module binds every foreign method in it, so a missing
//! or misnamed binding fails here too.

const std = @import("std");
const common = @import("common.zig");
const wren = common.wren;

fn run(source: [*:0]const u8) !void {
    // Silence raylib INFO logs on stdout so Zig's `--listen=-` test runner protocol isn't corrupted.
    common.r.SetTraceLogLevel(common.r.LOG_WARNING);
    var config: wren.WrenConfiguration = undefined;
    wren.wrenInitConfiguration(&config);
    config.writeFn = common.writeFn;
    config.errorFn = common.errorFn;
    config.bindForeignClassFn = common.bindForiegnClass;
    config.bindForeignMethodFn = common.bindForeignMethod;
    config.loadModuleFn = common.loadModule;

    const vm = wren.wrenNewVM(&config);
    defer wren.wrenFreeVM(vm);

    const result = wren.wrenInterpret(vm, "test", source);
    try std.testing.expectEqual(@as(c_uint, wren.WREN_RESULT_SUCCESS), @as(c_uint, @intCast(result)));
}

const prelude =
    \\import "raylib" for Raylib, Color, Vector2, Vector3, Vector4, Rectangle, Camera2D, Camera3D, Camera, Quaternion, Texture2D, Image, Matrix, FilePathList, Shader, Ray, BoundingBox, KeyCode, KeyboardKey, MouseButton, ConfigFlags, PixelFormat
    \\import "math" for Math
    \\import "builtin" for Build
    \\import "embed" for Load
    \\
    \\class Assert {
    \\  static eq(actual, expected, what) {
    \\    if (actual != expected) Fiber.abort("%(what): expected %(expected), got %(actual)")
    \\  }
    \\  static error(fn, expected) {
    \\    var fiber = Fiber.new(fn)
    \\    var actual = fiber.try()
    \\    if (actual != expected) Fiber.abort("expected error '%(expected)', got '%(actual)'")
    \\  }
    \\}
    \\
;

test "every module binds" {
    try run(prelude);
}

test "struct values" {
    try run(prelude ++
        \\var v = Vector2.new(1, 2)
        \\v.x = 3
        \\Assert.eq(v.x, 3, "setter")
        \\Assert.eq(Vector2.new().y, 0, "zero constructor")
        \\Assert.eq(v.toString, "Vector2(x: 3, y: 2)", "toString")
        \\Assert.eq(Color.new(1, 2, 3, 4).a, 4, "Color")
        \\Assert.eq(Color.Red.r, 230, "Color constants")
        \\Assert.eq(Color.new(300, -5, 1.9, 0).r, 255, "clamped to u8")
        \\Assert.eq(Color.new(300, -5, 1.9, 0).g, 0, "clamped to u8")
        \\Assert.eq(Color.new(300, -5, 1.9, 0).b, 1, "truncated")
        \\
        \\// Constructor arguments are in field order: offset, target, rotation, zoom.
        \\var cam = Camera2D.new(Vector2.new(1, 2), Vector2.new(3, 4), 45, 2)
        \\Assert.eq(cam.rotation, 45, "rotation")
        \\Assert.eq(cam.zoom, 2, "zoom")
        \\Assert.eq(cam.target.y, 4, "struct field")
        \\cam.target = Vector2.new(7, 8)
        \\Assert.eq(cam.target.x, 7, "struct field setter")
        \\
        \\Assert.eq(Camera, Camera3D, "class alias")
        \\Assert.eq(Quaternion, Vector4, "class alias")
    );
}

test "functions" {
    try run(prelude ++
        \\// Struct returns get the right class (they used to be tagged as Raylib).
        \\var p = Raylib.getSplinePointLinear(Vector2.new(0, 0), Vector2.new(10, 20), 0.5)
        \\Assert.eq(p is Vector2, true, "returned class")
        \\Assert.eq(p.x, 5, "returned x")
        \\Assert.eq(p.y, 10, "returned y")
        \\Assert.eq(Raylib.getCameraMatrix2D(Camera2D.new(Vector2.new(0, 0), Vector2.new(0, 0), 0, 1)) is Matrix, true, "Matrix")
        \\Assert.eq(Raylib.getSplinePointBezierQuad(Vector2.new(0, 0), Vector2.new(5, 5), Vector2.new(10, 0), 1).x, 10, "compat alias")
        \\
        \\Assert.eq(Raylib.checkCollisionRecs(Rectangle.new(0, 0, 10, 10), Rectangle.new(5, 5, 10, 10)), true, "Bool")
        \\Assert.eq(Raylib.colorToInt(Color.new(255, 0, 0, 255)), -16776961, "Num")
        \\Assert.eq(Raylib.fade(Color.new(10, 10, 10, 255), 0).a, 0, "Color return")
        \\Assert.eq(Raylib.textToUpper("abc"), "ABC", "static string return")
        \\Assert.eq(Raylib.getFileExtension("a/b.png"), ".png", "const string return")
        \\
        \\// Lists in.
        \\var square = [Vector2.new(0, 0), Vector2.new(2, 0), Vector2.new(2, 2), Vector2.new(0, 2)]
        \\Assert.eq(Raylib.checkCollisionPointPoly(Vector2.new(1, 1), square), true, "List of Vector2")
        \\Assert.eq(Raylib.checkCollisionPointPoly(Vector2.new(3, 1), square), false, "List of Vector2")
        \\Assert.eq(Raylib.loadUTF8([104, 105]), "hi", "List of Num, owned string")
        \\
        \\// Byte buffers are Strings.
        \\Assert.eq(Raylib.computeCRC32("hello"), 907060870, "bytes in")
        \\Assert.eq(Raylib.computeMD5("").count, 4, "fixed-length list out")
        \\Assert.eq(Raylib.encodeDataBase64("hello"), "aGVsbG8=", "owned string out")
        \\Assert.eq(Raylib.decodeDataBase64("aGVsbG8="), "hello", "bytes out")
        \\var packed = Raylib.compressData("hello hello hello hello")
        \\Assert.eq(Raylib.decompressData(packed), "hello hello hello hello", "round trip")
        \\
        \\var cps = Raylib.loadCodepoints("hé")
        \\Assert.eq(cps.count, 2, "codepoints")
        \\Assert.eq(cps[1], 233, "codepoints")
        \\Assert.eq(Raylib.getCodepointCount("hé"), 2, "codepoint count")
        \\
        \\// `Image *` arguments modify the object in place.
        \\var img = Raylib.genImageColor(4, 2, Color.Red)
        \\Assert.eq(img.width, 4, "image")
        \\Raylib.imageResize(img, 8, 6)
        \\Assert.eq(img.width, 8, "in-place width")
        \\Assert.eq(img.height, 6, "in-place height")
        \\Assert.eq(Raylib.getImageColor(img, 1, 1).r, 230, "image pixel")
        \\Raylib.unloadImage(img)
        \\
        \\Assert.eq(FilePathList.new().path(0), null, "FilePathList.path out of range")
        \\Assert.eq(Math.max(1, 2), 2, "math")
        \\Assert.eq(Math.abs(-2), 2, "math")
        \\Assert.eq(Build.shouldStop(), false, "builtin")
    );
}

test "enums" {
    try run(prelude ++
        \\Assert.eq(KeyCode.KEY_ENTER, 257, "KeyCode")
        \\Assert.eq(KeyboardKey.KEY_A, 65, "KeyboardKey")
        \\Assert.eq(MouseButton.MOUSE_BUTTON_RIGHT, 1, "MouseButton")
        \\Assert.eq(ConfigFlags.FLAG_WINDOW_RESIZABLE, 4, "ConfigFlags")
        \\Assert.eq(PixelFormat.PIXELFORMAT_UNCOMPRESSED_R8G8B8A8, 7, "PixelFormat")
    );
}

test "type errors are Wren errors" {
    try run(prelude ++
        \\Assert.error(Fn.new { Raylib.drawRectangleRec(Color.Red, Color.Red) }, "Raylib.drawRectangleRec(_,_): argument 1 must be Rectangle")
        \\Assert.error(Fn.new { Raylib.drawText(1, 2, 3, 4, Color.Red) }, "Raylib.drawText(_,_,_,_,_): argument 1 must be String")
        \\Assert.error(Fn.new { Raylib.drawPixel("x", 2, Color.Red) }, "Raylib.drawPixel(_,_,_): argument 1 must be Num")
        \\Assert.error(Fn.new { Raylib.checkCollisionPointPoly(Vector2.new(0, 0), [1, 2]) }, "Raylib.checkCollisionPointPoly(_,_): argument 2 must be a List of Vector2")
        \\Assert.error(Fn.new { Vector2.new("a", 1) }, "Vector2.new: argument 1 (x) must be Num")
        \\Assert.error(Fn.new { Vector2.new(1, 2).x = "a" }, "Vector2.x=: value must be Num")
        \\Assert.error(Fn.new { Camera2D.new(1, 2, 3, 4) }, "Camera2D.new: argument 1 (offset) must be Vector2")
        \\Assert.error(Fn.new { Raylib.setShaderValue(Shader.new(), 0, "x", 0) }, "Raylib.setShaderValue(_,_,_,_): argument 3 must be a Num or a List")
    );
}
