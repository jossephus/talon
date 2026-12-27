//! The `raylib` Wren module: only what raylib.h can't tell us.
//!
//! Everything else is bound automatically by `marshal.Module`: every function
//! in raylib.h becomes `Raylib.camelCaseName(...)`, every struct a foreign
//! class, every enum a class of constants. A function whose C signature can't
//! be marshalled directly (arrays, out-params, owned memory, callbacks...)
//! fails the build until it is listed in `excludes` or wrapped in `Overrides`.

const std = @import("std");
const common = @import("../common.zig");
const wren = common.wren;
const r = common.r;
const marshal = @import("marshal.zig");
/// Function and enum names, parameter names and doc comments, extracted from
/// raylib's raylib_api.json at build time (src/bindings/gen_meta.zig).
const meta = @import("raylib_meta");

const Raw = marshal.Raw;
const OwnedSlice = marshal.OwnedSlice;
const OwnedZString = marshal.OwnedZString;

/// The generated module: `methods`, `foreign_classes`, `writeSource`, `allocSource`.
pub const module = marshal.Module(r, meta, .{
    .name = "raylib",
    .class = "Raylib",
    .free = r.MemFree,
    .excludes = excludes,
    .overrides = Overrides,
    .extras = extras,
    .class_bodies = class_bodies,
    .enum_aliases = enum_aliases,
});
const B = module.B;

fn cPtr(comptime T: type, slice: []const T) [*c]T {
    return if (slice.len == 0) null else @ptrCast(@constCast(slice.ptr));
}

fn cConstPtr(comptime T: type, slice: []const T) [*c]const T {
    return if (slice.len == 0) null else @ptrCast(slice.ptr);
}

fn cLen(len: usize) c_int {
    return @intCast(@min(len, std.math.maxInt(c_int)));
}

fn ownedSlice(comptime T: type, ptr: [*c]T, count: c_int) ?OwnedSlice(T) {
    if (ptr == null) return null;
    const n: usize = @intCast(@max(count, 0));
    if (n == 0) {
        r.MemFree(@ptrCast(ptr));
        return .{ .slice = &.{} };
    }
    return .{ .slice = @as([*]const T, @ptrCast(ptr))[0..n] };
}

// -------------------------------------------------------------------------
// Excluded C functions
// -------------------------------------------------------------------------

const freed_automatically = "memory is freed automatically";
const no_callbacks = "C callbacks can't call into Wren (and some run on the audio thread)";
const raw_memory = "raw memory buffers have no Wren representation";

const excludes = .{
    // rcore
    .{ "GetWindowHandle", "native handle" },
    .{ "SetShaderValueV", "use setShaderValue with a List" },
    .{ "UnloadRandomSequence", freed_automatically },
    .{ "SetTraceLogCallback", no_callbacks },
    .{ "MemAlloc", raw_memory },
    .{ "MemRealloc", raw_memory },
    .{ "MemFree", raw_memory },
    .{ "UnloadFileData", freed_automatically },
    .{ "UnloadFileText", freed_automatically },
    .{ "SetLoadFileDataCallback", no_callbacks },
    .{ "SetSaveFileDataCallback", no_callbacks },
    .{ "SetLoadFileTextCallback", no_callbacks },
    .{ "SetSaveFileTextCallback", no_callbacks },

    // rtextures
    .{ "LoadImageColors", "one Color per pixel; use getImageColor" },
    .{ "UnloadImageColors", freed_automatically },
    .{ "UnloadImagePalette", freed_automatically },
    .{ "UpdateTexture", raw_memory },
    .{ "UpdateTextureRec", raw_memory },
    .{ "GetPixelColor", raw_memory },
    .{ "SetPixelColor", raw_memory },

    // rtext
    .{ "LoadFontData", "low-level glyph data" },
    .{ "GenImageFontAtlas", "low-level glyph data" },
    .{ "UnloadFontData", "low-level glyph data" },
    .{ "UnloadUTF8", freed_automatically },
    .{ "UnloadCodepoints", freed_automatically },
    .{ "LoadTextLines", "use String.split" },
    .{ "UnloadTextLines", freed_automatically },
    .{ "TextCopy", "C string buffers" },
    .{ "TextAppend", "C string buffers" },
    .{ "TextFormat", "use string interpolation" },
    .{ "TextJoin", "use List.join" },
    .{ "TextSplit", "use String.split" },
    .{ "TextReplaceAlloc", "same as textReplace" },
    .{ "TextReplaceBetweenAlloc", "same as textReplaceBetween" },
    .{ "TextInsertAlloc", "same as textInsert" },

    // rmodels
    .{ "UpdateMeshBuffer", raw_memory },
    .{ "UnloadModelAnimations", "use unloadModelAnimation on each animation" },

    // raudio
    .{ "UpdateSound", raw_memory },
    .{ "UpdateAudioStream", raw_memory },
    .{ "LoadWaveSamples", raw_memory },
    .{ "UnloadWaveSamples", raw_memory },
    .{ "SetAudioStreamCallback", no_callbacks },
    .{ "AttachAudioStreamProcessor", no_callbacks },
    .{ "DetachAudioStreamProcessor", no_callbacks },
    .{ "AttachAudioMixedProcessor", no_callbacks },
    .{ "DetachAudioMixedProcessor", no_callbacks },
};

// -------------------------------------------------------------------------
// Plain Zig wrappers for C functions with arrays, out-params, or owned returns
// -------------------------------------------------------------------------

const Overrides = struct {
    // rcore: window, shaders, misc

    /// Also true once a stop was requested (hot reload, the web playground's
    /// Stop button), so every `while (!Raylib.windowShouldClose())` game loop
    /// can be stopped without the game having to check `Build.shouldStop()`.
    pub fn WindowShouldClose() bool {
        return common.stop_requested.load(.acquire) or r.WindowShouldClose();
    }
    pub fn SetWindowIcons(images: []const r.Image) void {
        r.SetWindowIcons(cPtr(r.Image, images), cLen(images.len));
    }
    pub const SetShaderValue = Raw{
        .func = setShaderValue,
        .arity = 4,
        .params = "shader, locIndex, value, uniformType",
    };
    pub fn LoadRandomSequence(count: c_uint, min: c_int, max: c_int) ?OwnedSlice(c_int) {
        const ptr = r.LoadRandomSequence(count, min, max);
        if (ptr == null) return null;
        return .{ .slice = @as([*]const c_int, @ptrCast(ptr))[0..count] };
    }
    pub fn TraceLog(logLevel: c_int, text: [*c]const u8) void {
        r.TraceLog(logLevel, @as([*c]const u8, "%s"), text);
    }

    // rcore: files (byte buffers are Wren Strings)
    pub fn LoadFileData(fileName: [*c]const u8) ?OwnedSlice(u8) {
        var size: c_int = 0;
        return ownedSlice(u8, r.LoadFileData(fileName, &size), size);
    }
    pub fn SaveFileData(fileName: [*c]const u8, data: []const u8) bool {
        return r.SaveFileData(fileName, @ptrCast(cPtr(u8, data)), cLen(data.len));
    }
    pub fn ExportDataAsCode(data: []const u8, fileName: [*c]const u8) bool {
        return r.ExportDataAsCode(cConstPtr(u8, data), cLen(data.len), fileName);
    }
    pub fn LoadFileText(fileName: [*c]const u8) OwnedZString {
        return .{ .ptr = r.LoadFileText(fileName) };
    }

    // rcore: compression, encoding, hashing
    pub fn CompressData(data: []const u8) ?OwnedSlice(u8) {
        var out_len: c_int = 0;
        return ownedSlice(u8, r.CompressData(cConstPtr(u8, data), cLen(data.len), &out_len), out_len);
    }
    pub fn DecompressData(compData: []const u8) ?OwnedSlice(u8) {
        var out_len: c_int = 0;
        return ownedSlice(u8, r.DecompressData(cConstPtr(u8, compData), cLen(compData.len), &out_len), out_len);
    }
    pub fn EncodeDataBase64(data: []const u8) OwnedZString {
        var out_len: c_int = 0;
        return .{ .ptr = r.EncodeDataBase64(cConstPtr(u8, data), cLen(data.len), &out_len) };
    }
    pub fn DecodeDataBase64(text: [*c]const u8) ?OwnedSlice(u8) {
        var out_len: c_int = 0;
        return ownedSlice(u8, r.DecodeDataBase64(text, &out_len), out_len);
    }
    pub fn ComputeCRC32(data: []const u8) c_uint {
        return r.ComputeCRC32(cPtr(u8, data), cLen(data.len));
    }
    pub fn ComputeMD5(data: []const u8) ?[]const c_uint {
        const ptr = r.ComputeMD5(cPtr(u8, data), cLen(data.len));
        return if (ptr == null) null else @as([*]const c_uint, @ptrCast(ptr))[0..4];
    }
    pub fn ComputeSHA1(data: []const u8) ?[]const c_uint {
        const ptr = r.ComputeSHA1(cPtr(u8, data), cLen(data.len));
        return if (ptr == null) null else @as([*]const c_uint, @ptrCast(ptr))[0..5];
    }
    pub fn ComputeSHA256(data: []const u8) ?[]const c_uint {
        const ptr = r.ComputeSHA256(cPtr(u8, data), cLen(data.len));
        return if (ptr == null) null else @as([*]const c_uint, @ptrCast(ptr))[0..8];
    }

    // rshapes: point lists are Lists of Vector2
    pub fn DrawLineStrip(points: []const r.Vector2, color: r.Color) void {
        r.DrawLineStrip(cConstPtr(r.Vector2, points), cLen(points.len), color);
    }
    pub fn DrawTriangleFan(points: []const r.Vector2, color: r.Color) void {
        r.DrawTriangleFan(cConstPtr(r.Vector2, points), cLen(points.len), color);
    }
    pub fn DrawTriangleStrip(points: []const r.Vector2, color: r.Color) void {
        r.DrawTriangleStrip(cConstPtr(r.Vector2, points), cLen(points.len), color);
    }
    pub fn DrawSplineLinear(points: []const r.Vector2, thick: f32, color: r.Color) void {
        r.DrawSplineLinear(cConstPtr(r.Vector2, points), cLen(points.len), thick, color);
    }
    pub fn DrawSplineBasis(points: []const r.Vector2, thick: f32, color: r.Color) void {
        r.DrawSplineBasis(cConstPtr(r.Vector2, points), cLen(points.len), thick, color);
    }
    pub fn DrawSplineCatmullRom(points: []const r.Vector2, thick: f32, color: r.Color) void {
        r.DrawSplineCatmullRom(cConstPtr(r.Vector2, points), cLen(points.len), thick, color);
    }
    pub fn DrawSplineBezierQuadratic(points: []const r.Vector2, thick: f32, color: r.Color) void {
        r.DrawSplineBezierQuadratic(cConstPtr(r.Vector2, points), cLen(points.len), thick, color);
    }
    pub fn DrawSplineBezierCubic(points: []const r.Vector2, thick: f32, color: r.Color) void {
        r.DrawSplineBezierCubic(cConstPtr(r.Vector2, points), cLen(points.len), thick, color);
    }
    pub fn CheckCollisionPointPoly(point: r.Vector2, points: []const r.Vector2) bool {
        return r.CheckCollisionPointPoly(point, cConstPtr(r.Vector2, points), cLen(points.len));
    }

    // rtextures
    pub fn LoadImageAnim(fileName: [*c]const u8) r.Image {
        var frames: c_int = 0;
        return r.LoadImageAnim(fileName, &frames);
    }
    pub fn LoadImageAnimFromMemory(fileType: [*c]const u8, fileData: []const u8) r.Image {
        var frames: c_int = 0;
        return r.LoadImageAnimFromMemory(fileType, cConstPtr(u8, fileData), cLen(fileData.len), &frames);
    }
    pub fn LoadImageFromMemory(fileType: [*c]const u8, fileData: []const u8) r.Image {
        return r.LoadImageFromMemory(fileType, cConstPtr(u8, fileData), cLen(fileData.len));
    }
    pub fn ExportImageToMemory(image: r.Image, fileType: [*c]const u8) ?OwnedSlice(u8) {
        var size: c_int = 0;
        return ownedSlice(u8, r.ExportImageToMemory(image, fileType, &size), size);
    }
    pub fn ImageKernelConvolution(image: [*c]r.Image, kernel: []const f32) void {
        r.ImageKernelConvolution(image, cConstPtr(f32, kernel), cLen(kernel.len));
    }
    pub fn LoadImagePalette(image: r.Image, maxPaletteSize: c_int) ?OwnedSlice(r.Color) {
        var count: c_int = 0;
        return ownedSlice(r.Color, r.LoadImagePalette(image, maxPaletteSize, &count), count);
    }
    pub fn ImageDrawLineStrip(dst: [*c]r.Image, points: []const r.Vector2, color: r.Color) void {
        r.ImageDrawLineStrip(dst, cConstPtr(r.Vector2, points), cLen(points.len), color);
    }
    pub fn ImageDrawTriangleFan(dst: [*c]r.Image, points: []const r.Vector2, color: r.Color) void {
        r.ImageDrawTriangleFan(dst, cConstPtr(r.Vector2, points), cLen(points.len), color);
    }
    pub fn ImageDrawTriangleStrip(dst: [*c]r.Image, points: []const r.Vector2, color: r.Color) void {
        r.ImageDrawTriangleStrip(dst, cConstPtr(r.Vector2, points), cLen(points.len), color);
    }

    // rtext: codepoint lists are Lists of Num
    pub fn LoadFontEx(fileName: [*c]const u8, fontSize: c_int, codepoints: []const c_int) r.Font {
        return r.LoadFontEx(fileName, fontSize, cPtr(c_int, codepoints), cLen(codepoints.len));
    }
    pub fn LoadFontFromMemory(fileType: [*c]const u8, fileData: []const u8, fontSize: c_int, codepoints: []const c_int) r.Font {
        return r.LoadFontFromMemory(fileType, cConstPtr(u8, fileData), cLen(fileData.len), fontSize, cPtr(c_int, codepoints), cLen(codepoints.len));
    }
    pub fn DrawTextCodepoints(font: r.Font, codepoints: []const c_int, position: r.Vector2, fontSize: f32, spacing: f32, tint: r.Color) void {
        r.DrawTextCodepoints(font, cConstPtr(c_int, codepoints), cLen(codepoints.len), position, fontSize, spacing, tint);
    }
    pub fn MeasureTextCodepoints(font: r.Font, codepoints: []const c_int, fontSize: f32, spacing: f32) r.Vector2 {
        return r.MeasureTextCodepoints(font, cConstPtr(c_int, codepoints), cLen(codepoints.len), fontSize, spacing);
    }
    pub fn LoadUTF8(codepoints: []const c_int) OwnedZString {
        return .{ .ptr = r.LoadUTF8(cConstPtr(c_int, codepoints), cLen(codepoints.len)) };
    }
    pub fn LoadCodepoints(text: [*c]const u8) ?OwnedSlice(c_int) {
        var count: c_int = 0;
        return ownedSlice(c_int, r.LoadCodepoints(text, &count), count);
    }
    pub fn GetCodepoint(text: [*c]const u8) c_int {
        var size: c_int = 0;
        return r.GetCodepoint(text, &size);
    }
    pub fn GetCodepointNext(text: [*c]const u8) c_int {
        var size: c_int = 0;
        return r.GetCodepointNext(text, &size);
    }
    pub fn GetCodepointPrevious(text: [*c]const u8) c_int {
        var size: c_int = 0;
        return r.GetCodepointPrevious(text, &size);
    }
    pub fn CodepointToUTF8(codepoint: c_int) [*c]const u8 {
        var size: c_int = 0;
        return r.CodepointToUTF8(codepoint, &size);
    }
    // Static-buffer string returns (`char *` -> `const char *`, copied into Wren).
    pub fn GetTextBetween(text: [*c]const u8, begin: [*c]const u8, end: [*c]const u8) [*c]const u8 {
        return r.GetTextBetween(text, begin, end);
    }
    pub fn TextReplace(text: [*c]const u8, search: [*c]const u8, replacement: [*c]const u8) [*c]const u8 {
        return r.TextReplace(text, search, replacement);
    }
    pub fn TextReplaceBetween(text: [*c]const u8, begin: [*c]const u8, end: [*c]const u8, replacement: [*c]const u8) [*c]const u8 {
        return r.TextReplaceBetween(text, begin, end, replacement);
    }
    pub fn TextInsert(text: [*c]const u8, insert: [*c]const u8, position: c_int) [*c]const u8 {
        return r.TextInsert(text, insert, position);
    }
    pub fn TextToUpper(text: [*c]const u8) [*c]const u8 {
        return r.TextToUpper(text);
    }
    pub fn TextToLower(text: [*c]const u8) [*c]const u8 {
        return r.TextToLower(text);
    }
    pub fn TextToPascal(text: [*c]const u8) [*c]const u8 {
        return r.TextToPascal(text);
    }
    pub fn TextToSnake(text: [*c]const u8) [*c]const u8 {
        return r.TextToSnake(text);
    }
    pub fn TextToCamel(text: [*c]const u8) [*c]const u8 {
        return r.TextToCamel(text);
    }

    // rmodels
    pub fn DrawTriangleStrip3D(points: []const r.Vector3, color: r.Color) void {
        r.DrawTriangleStrip3D(cConstPtr(r.Vector3, points), cLen(points.len), color);
    }
    pub fn DrawMeshInstanced(mesh: r.Mesh, material: r.Material, transforms: []const r.Matrix) void {
        r.DrawMeshInstanced(mesh, material, cConstPtr(r.Matrix, transforms), cLen(transforms.len));
    }
    // The array is freed; the Materials / ModelAnimations themselves live on
    // in Wren until unloadMaterial / unloadModelAnimation.
    pub fn LoadMaterials(fileName: [*c]const u8) ?OwnedSlice(r.Material) {
        var count: c_int = 0;
        return ownedSlice(r.Material, r.LoadMaterials(fileName, &count), count);
    }
    pub fn LoadModelAnimations(fileName: [*c]const u8) ?OwnedSlice(r.ModelAnimation) {
        var count: c_int = 0;
        return ownedSlice(r.ModelAnimation, r.LoadModelAnimations(fileName, &count), count);
    }

    // raudio
    pub fn LoadWaveFromMemory(fileType: [*c]const u8, fileData: []const u8) r.Wave {
        return r.LoadWaveFromMemory(fileType, cConstPtr(u8, fileData), cLen(fileData.len));
    }
    pub fn LoadMusicStreamFromMemory(fileType: [*c]const u8, data: []const u8) r.Music {
        return r.LoadMusicStreamFromMemory(fileType, cConstPtr(u8, data), cLen(data.len));
    }
};

/// Methods beyond the raylib API: methods on the foreign classes, and old
/// names kept so existing scripts keep working.
const extras = .{
    .{ "Texture2D", .static, "loadTexture", r.LoadTexture },
    .{ "Texture2D", .method, "unloadTexture", r.UnloadTexture },
    .{ "Rectangle", .method, "drawRectangleRec", r.DrawRectangleRec },
    .{ "Camera2D", .method, "beginMode2D", r.BeginMode2D },
    .{ "Camera2D", .method, "endMode2D", endMode2D },
    .{ "FilePathList", .method, "path", filePath },
    .{ "Raylib", .static, "setModelMaterialTexture", setModelMaterialTexture },
    .{ "Raylib", .static, "setModelShader", setModelShader },
    .{ "Raylib", .static, "unloadModelAnimation", unloadModelAnimation },
    // Renamed or removed in raylib 6.
    .{ "Raylib", .static, "endTextureMode", endTextureModeCompat },
    .{ "Raylib", .static, "getSplinePointBezierQuad", r.GetSplinePointBezierQuadratic },
    .{ "Raylib", .static, "imageDrawTriangleEx", r.ImageDrawTriangleGradient },
    .{ "Raylib", .static, "imageDraw", imageDrawCompat },
    .{ "Raylib", .static, "updateModelAnimationBones", r.UpdateModelAnimation },
};

/// Extra Wren code inside a generated class body.
const class_bodies = .{
    .{ "Color",
        \\  static LightGray  { Color.new(200, 200, 200, 255) }
        \\  static Gray       { Color.new(130, 130, 130, 255) }
        \\  static DarkGray   { Color.new(80, 80, 80, 255) }
        \\  static Yellow     { Color.new(253, 249, 0, 255) }
        \\  static Gold       { Color.new(255, 203, 0, 255) }
        \\  static Orange     { Color.new(255, 161, 0, 255) }
        \\  static Pink       { Color.new(255, 109, 194, 255) }
        \\  static Red        { Color.new(230, 41, 55, 255) }
        \\  static Maroon     { Color.new(190, 33, 55, 255) }
        \\  static Green      { Color.new(0, 228, 48, 255) }
        \\  static Lime       { Color.new(0, 158, 47, 255) }
        \\  static DarkGreen  { Color.new(0, 117, 44, 255) }
        \\  static SkyBlue    { Color.new(102, 191, 255, 255) }
        \\  static Blue       { Color.new(0, 121, 241, 255) }
        \\  static DarkBlue   { Color.new(0, 82, 172, 255) }
        \\  static Purple     { Color.new(200, 122, 255, 255) }
        \\  static Violet     { Color.new(135, 60, 190, 255) }
        \\  static DarkPurple { Color.new(112, 31, 126, 255) }
        \\  static Beige      { Color.new(211, 176, 131, 255) }
        \\  static Brown      { Color.new(127, 106, 79, 255) }
        \\  static DarkBrown  { Color.new(76, 63, 47, 255) }
        \\  static White      { Color.new(255, 255, 255, 255) }
        \\  static Black      { Color.new(0, 0, 0, 255) }
        \\  static Blank      { Color.new(0, 0, 0, 0) }
        \\  static Magenta    { Color.new(255, 0, 255, 255) }
        \\  static RayWhite   { Color.new(245, 245, 245, 255) }
        \\
    },
};

/// Enum classes also exported under another name.
const enum_aliases = [_][2][]const u8{
    // `KeyCode` predates the generated enums.
    .{ "KeyCode", "KeyboardKey" },
};

// -------------------------------------------------------------------------
// Hand-written helpers used above
// -------------------------------------------------------------------------

fn endMode2D(_: r.Camera2D) void {
    r.EndMode2D();
}

fn endTextureModeCompat(_: r.RenderTexture) void {
    r.EndTextureMode();
}

fn imageDrawCompat(dst: [*c]r.Image, src: r.Image, srcRec: r.Rectangle, dstRec: r.Rectangle, tint: r.Color) void {
    r.ImageDrawImagePro(dst, src, srcRec, dstRec, .{ .x = 0, .y = 0 }, 0, tint);
}

/// Path `index` of a FilePathList, or null when out of range.
fn filePath(list: r.FilePathList, index: c_int) [*c]const u8 {
    if (index < 0 or index >= list.count) return null;
    return list.paths[@intCast(index)];
}

/// Sets a texture on one of a model's materials (`model.materials[i].maps[mapType]`).
fn setModelMaterialTexture(model: r.Model, materialIndex: c_int, mapType: c_int, texture: r.Texture) bool {
    if (materialIndex < 0 or materialIndex >= model.materialCount) return false;
    r.SetMaterialTexture(&model.materials[@intCast(materialIndex)], mapType, texture);
    return true;
}

/// Draws every material of a model with `shader` (e.g. one loaded with
/// loadShaderFromMemory). Wren has no way to reach `model.materials`.
fn setModelShader(model: r.Model, shader: r.Shader) void {
    for (0..@intCast(@max(model.materialCount, 0))) |i| model.materials[i].shader = shader;
}

/// Frees one animation returned by loadModelAnimations.
fn unloadModelAnimation(anim: r.ModelAnimation) void {
    if (anim.keyframePoses == null) return;
    const poses = anim.keyframePoses;
    for (0..@intCast(@max(anim.keyframeCount, 0))) |i| r.MemFree(@ptrCast(poses[i]));
    r.MemFree(@ptrCast(poses));
}

/// `value` is a Num or a List of up to 16 Nums.
fn setShaderValue(vm: ?*wren.WrenVM) callconv(.c) void {
    const what = "Raylib.setShaderValue(_,_,_,_)";
    const shader = B.getScalar(r.Shader, vm, 1) catch return B.abort(vm, what ++ ": argument 1 must be Shader");
    const loc = B.getScalar(c_int, vm, 2) catch return B.abort(vm, what ++ ": argument 2 must be Num");
    const kind = B.getScalar(c_int, vm, 4) catch return B.abort(vm, what ++ ": argument 4 must be Num");

    var values: [16]f64 = @splat(0);
    switch (wren.wrenGetSlotType(vm, 3)) {
        wren.WREN_TYPE_NUM => values[0] = wren.wrenGetSlotDouble(vm, 3),
        wren.WREN_TYPE_LIST => {
            const count: usize = @intCast(wren.wrenGetListCount(vm, 3));
            if (count > values.len) return B.abort(vm, what ++ ": at most 16 values");
            for (values[0..count], 0..) |*v, i| {
                // Slot 0 (the Raylib class) is free to use.
                wren.wrenGetListElement(vm, 3, @intCast(i), 0);
                v.* = B.getScalar(f64, vm, 0) catch return B.abort(vm, what ++ ": argument 3 must be a List of Num");
            }
        },
        else => return B.abort(vm, what ++ ": argument 3 must be a Num or a List"),
    }

    if (kind <= r.SHADER_UNIFORM_VEC4) {
        var floats: [16]f32 = undefined;
        for (&floats, values) |*f, v| f.* = @floatCast(v);
        r.SetShaderValue(shader, loc, &floats, kind);
    } else {
        var ints: [16]c_int = undefined;
        for (&ints, values) |*n, v| n.* = @intFromFloat(@trunc(std.math.clamp(v, -2147483648.0, 2147483647.0)));
        r.SetShaderValue(shader, loc, &ints, kind);
    }
    wren.wrenSetSlotNull(vm, 0);
}
