//! The `raylib` Wren module.
//!
//! This file is the single source of truth for the raylib bindings. Every
//! function declared in raylib.h is bound automatically as a static method on
//! `Raylib` (`InitWindow` -> `Raylib.initWindow(width, height, title)`), and
//! every raylib enum becomes a Wren class of constants. Argument and return
//! types come from translate-c, so:
//!
//!   * a function whose signature can be marshalled needs no entry here;
//!   * a function that can't (arrays, out-params, owned memory, callbacks...)
//!     fails the build until it gets an entry in `specs` below.
//!
//! The Wren source of the module is generated too; see `source`.

const std = @import("std");
const common = @import("../common.zig");
const wren = common.wren;
const r = common.r;
const marshal = @import("marshal.zig");
/// Function and enum names, parameter names and doc comments, extracted from
/// raylib.h with arocc at build time (src/bindings/gen_meta.zig).
const meta = @import("raylib_meta");

const S = marshal.Spec;

/// raylib structs exposed as Wren foreign classes. Each C type appears once
/// (`Texture` and `Texture2D` are the same type); see `class_aliases`.
pub const classes = [_]marshal.ClassDef{
    .{ .name = "Vector2", .T = r.Vector2 },
    .{ .name = "Vector3", .T = r.Vector3 },
    .{ .name = "Vector4", .T = r.Vector4 },
    .{ .name = "Matrix", .T = r.Matrix },
    .{ .name = "Color", .T = r.Color },
    .{ .name = "Rectangle", .T = r.Rectangle },
    .{ .name = "Image", .T = r.Image },
    .{ .name = "Texture2D", .T = r.Texture },
    .{ .name = "RenderTexture2D", .T = r.RenderTexture },
    .{ .name = "NPatchInfo", .T = r.NPatchInfo },
    .{ .name = "GlyphInfo", .T = r.GlyphInfo },
    .{ .name = "Font", .T = r.Font },
    .{ .name = "Camera3D", .T = r.Camera3D },
    .{ .name = "Camera2D", .T = r.Camera2D },
    .{ .name = "Mesh", .T = r.Mesh },
    .{ .name = "Shader", .T = r.Shader },
    .{ .name = "MaterialMap", .T = r.MaterialMap },
    .{ .name = "Material", .T = r.Material },
    .{ .name = "Transform", .T = r.Transform },
    .{ .name = "BoneInfo", .T = r.BoneInfo },
    .{ .name = "ModelSkeleton", .T = r.ModelSkeleton },
    .{ .name = "Model", .T = r.Model },
    .{ .name = "ModelAnimation", .T = r.ModelAnimation },
    .{ .name = "Ray", .T = r.Ray },
    .{ .name = "RayCollision", .T = r.RayCollision },
    .{ .name = "BoundingBox", .T = r.BoundingBox },
    .{ .name = "Wave", .T = r.Wave },
    .{ .name = "AudioStream", .T = r.AudioStream },
    .{ .name = "Sound", .T = r.Sound },
    .{ .name = "Music", .T = r.Music },
    .{ .name = "VrDeviceInfo", .T = r.VrDeviceInfo },
    .{ .name = "VrStereoConfig", .T = r.VrStereoConfig },
    .{ .name = "FilePathList", .T = r.FilePathList },
    .{ .name = "AutomationEvent", .T = r.AutomationEvent },
    .{ .name = "AutomationEventList", .T = r.AutomationEventList },
};

/// Other names for the classes above (C typedefs), as module variables.
const class_aliases = [_][2][]const u8{
    .{ "Quaternion", "Vector4" },
    .{ "Texture", "Texture2D" },
    .{ "TextureCubemap", "Texture2D" },
    .{ "RenderTexture", "RenderTexture2D" },
    .{ "Camera", "Camera3D" },
};

const B = marshal.Binder("raylib", &classes, r.MemFree);

// -------------------------------------------------------------------------
// Functions that need more than their C signature
// -------------------------------------------------------------------------

/// Freed automatically when its Load* counterpart returns.
const freed_automatically = S{ .exclude = "memory is freed automatically" };
const no_callbacks = S{ .exclude = "C callbacks can't call into Wren (and some run on the audio thread)" };
const raw_memory = S{ .exclude = "raw memory buffers have no Wren representation" };

/// Keyed by C function name. A value is a `Spec`, a Zig function with the
/// same name in Wren, or a `Raw` foreign method.
const specs = .{
    // rcore: window, shaders, misc
    .{ "SetWindowIcons", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "GetWindowHandle", S{ .exclude = "native handle" } },
    .{ "SetShaderValue", Raw{ .func = setShaderValue, .params = "shader, locIndex, value, uniformType" } },
    .{ "SetShaderValueV", S{ .exclude = "use setShaderValue with a List" } },
    .{ "LoadRandomSequence", S{ .ret_len = .{ .param = 0 }, .ret_owned = true } },
    .{ "UnloadRandomSequence", freed_automatically },
    .{ "TraceLog", traceLog },
    .{ "SetTraceLogCallback", no_callbacks },
    .{ "MemAlloc", raw_memory },
    .{ "MemRealloc", raw_memory },
    .{ "MemFree", raw_memory },

    // rcore: files (byte buffers are Wren Strings)
    .{ "LoadFileData", S{ .out = &.{1}, .ret_len = .{ .param = 1 }, .ret_owned = true } },
    .{ "UnloadFileData", freed_automatically },
    .{ "SaveFileData", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "ExportDataAsCode", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "LoadFileText", S{ .ret_string = true, .ret_owned = true } },
    .{ "UnloadFileText", freed_automatically },
    .{ "SetLoadFileDataCallback", no_callbacks },
    .{ "SetSaveFileDataCallback", no_callbacks },
    .{ "SetLoadFileTextCallback", no_callbacks },
    .{ "SetSaveFileTextCallback", no_callbacks },

    // rcore: compression, encoding, hashing
    .{ "CompressData", S{ .arrays = &.{.{ 0, 1 }}, .out = &.{2}, .ret_len = .{ .param = 2 }, .ret_owned = true } },
    .{ "DecompressData", S{ .arrays = &.{.{ 0, 1 }}, .out = &.{2}, .ret_len = .{ .param = 2 }, .ret_owned = true } },
    .{ "EncodeDataBase64", S{ .arrays = &.{.{ 0, 1 }}, .out = &.{2}, .ret_string = true, .ret_owned = true } },
    .{ "DecodeDataBase64", S{ .out = &.{1}, .ret_len = .{ .param = 1 }, .ret_owned = true } },
    .{ "ComputeCRC32", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "ComputeMD5", S{ .arrays = &.{.{ 0, 1 }}, .ret_len = .{ .fixed = 4 } } },
    .{ "ComputeSHA1", S{ .arrays = &.{.{ 0, 1 }}, .ret_len = .{ .fixed = 5 } } },
    .{ "ComputeSHA256", S{ .arrays = &.{.{ 0, 1 }}, .ret_len = .{ .fixed = 8 } } },

    // rshapes: point lists are Lists of Vector2
    .{ "DrawLineStrip", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawTriangleFan", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawTriangleStrip", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawSplineLinear", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawSplineBasis", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawSplineCatmullRom", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawSplineBezierQuadratic", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawSplineBezierCubic", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "CheckCollisionPointPoly", S{ .arrays = &.{.{ 1, 2 }} } },

    // rtextures
    .{ "LoadImageAnim", S{ .out = &.{1} } },
    .{ "LoadImageAnimFromMemory", S{ .arrays = &.{.{ 1, 2 }}, .out = &.{3} } },
    .{ "LoadImageFromMemory", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "ExportImageToMemory", S{ .out = &.{2}, .ret_len = .{ .param = 2 }, .ret_owned = true } },
    .{ "ImageKernelConvolution", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "LoadImageColors", S{ .exclude = "one Color per pixel; use getImageColor" } },
    .{ "UnloadImageColors", freed_automatically },
    .{ "LoadImagePalette", S{ .out = &.{2}, .ret_len = .{ .param = 2 }, .ret_owned = true } },
    .{ "UnloadImagePalette", freed_automatically },
    .{ "ImageDrawLineStrip", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "ImageDrawTriangleFan", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "ImageDrawTriangleStrip", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "UpdateTexture", raw_memory },
    .{ "UpdateTextureRec", raw_memory },
    .{ "GetPixelColor", raw_memory },
    .{ "SetPixelColor", raw_memory },

    // rtext: codepoint lists are Lists of Num
    .{ "LoadFontEx", S{ .arrays = &.{.{ 2, 3 }} } },
    .{ "LoadFontFromMemory", S{ .arrays = &.{ .{ 1, 2 }, .{ 4, 5 } } } },
    .{ "LoadFontData", S{ .exclude = "low-level glyph data" } },
    .{ "GenImageFontAtlas", S{ .exclude = "low-level glyph data" } },
    .{ "UnloadFontData", S{ .exclude = "low-level glyph data" } },
    .{ "DrawTextCodepoints", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "MeasureTextCodepoints", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "LoadUTF8", S{ .arrays = &.{.{ 0, 1 }}, .ret_string = true, .ret_owned = true } },
    .{ "UnloadUTF8", freed_automatically },
    .{ "LoadCodepoints", S{ .out = &.{1}, .ret_len = .{ .param = 1 }, .ret_owned = true } },
    .{ "UnloadCodepoints", freed_automatically },
    .{ "GetCodepoint", S{ .out = &.{1} } },
    .{ "GetCodepointNext", S{ .out = &.{1} } },
    .{ "GetCodepointPrevious", S{ .out = &.{1} } },
    .{ "CodepointToUTF8", S{ .out = &.{1} } },
    .{ "LoadTextLines", S{ .exclude = "use String.split" } },
    .{ "UnloadTextLines", freed_automatically },
    .{ "TextCopy", S{ .exclude = "C string buffers" } },
    .{ "TextAppend", S{ .exclude = "C string buffers" } },
    .{ "TextFormat", S{ .exclude = "use string interpolation" } },
    .{ "TextJoin", S{ .exclude = "use List.join" } },
    .{ "TextSplit", S{ .exclude = "use String.split" } },
    // These return a static buffer, which is copied into a Wren String.
    .{ "GetTextBetween", S{ .ret_string = true } },
    .{ "TextReplace", S{ .ret_string = true } },
    .{ "TextReplaceBetween", S{ .ret_string = true } },
    .{ "TextInsert", S{ .ret_string = true } },
    .{ "TextToUpper", S{ .ret_string = true } },
    .{ "TextToLower", S{ .ret_string = true } },
    .{ "TextToPascal", S{ .ret_string = true } },
    .{ "TextToSnake", S{ .ret_string = true } },
    .{ "TextToCamel", S{ .ret_string = true } },
    .{ "TextReplaceAlloc", S{ .exclude = "same as textReplace" } },
    .{ "TextReplaceBetweenAlloc", S{ .exclude = "same as textReplaceBetween" } },
    .{ "TextInsertAlloc", S{ .exclude = "same as textInsert" } },

    // rmodels
    .{ "DrawTriangleStrip3D", S{ .arrays = &.{.{ 0, 1 }} } },
    .{ "DrawMeshInstanced", S{ .arrays = &.{.{ 2, 3 }} } },
    .{ "UpdateMeshBuffer", raw_memory },
    // The array is freed; the Materials / ModelAnimations themselves live on
    // in Wren until unloadMaterial / unloadModelAnimation.
    .{ "LoadMaterials", S{ .out = &.{1}, .ret_len = .{ .param = 1 }, .ret_owned = true } },
    .{ "LoadModelAnimations", S{ .out = &.{1}, .ret_len = .{ .param = 1 }, .ret_owned = true } },
    .{ "UnloadModelAnimations", S{ .exclude = "use unloadModelAnimation on each animation" } },

    // raudio
    .{ "LoadWaveFromMemory", S{ .arrays = &.{.{ 1, 2 }} } },
    .{ "LoadMusicStreamFromMemory", S{ .arrays = &.{.{ 1, 2 }} } },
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

/// A hand-written foreign method, for the rare binding that doesn't fit the
/// generated wrapper.
const Raw = struct {
    func: marshal.ForeignMethod,
    params: []const u8,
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

fn traceLog(logLevel: c_int, text: [*c]const u8) void {
    r.TraceLog(logLevel, @as([*c]const u8, "%s"), text);
}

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
    const shader = B.get(r.Shader, vm, 1, undefined) catch return B.abort(vm, what ++ ": argument 1 must be Shader");
    const loc = B.get(c_int, vm, 2, undefined) catch return B.abort(vm, what ++ ": argument 2 must be Num");
    const kind = B.get(c_int, vm, 4, undefined) catch return B.abort(vm, what ++ ": argument 4 must be Num");

    var values: [16]f64 = @splat(0);
    switch (wren.wrenGetSlotType(vm, 3)) {
        wren.WREN_TYPE_NUM => values[0] = wren.wrenGetSlotDouble(vm, 3),
        wren.WREN_TYPE_LIST => {
            const count: usize = @intCast(wren.wrenGetListCount(vm, 3));
            if (count > values.len) return B.abort(vm, what ++ ": at most 16 values");
            for (values[0..count], 0..) |*v, i| {
                // Slot 0 (the Raylib class) is free to use.
                wren.wrenGetListElement(vm, 3, @intCast(i), 0);
                v.* = B.get(f64, vm, 0, undefined) catch return B.abort(vm, what ++ ": argument 3 must be a List of Num");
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

// -------------------------------------------------------------------------
// Generation
// -------------------------------------------------------------------------

const api: []const meta.Function = &meta.functions;
const header_enums: []const meta.Enum = &meta.enums;

fn findFunction(comptime name: []const u8) bool {
    for (api) |f| if (std.mem.eql(u8, f.name, name)) return true;
    return false;
}

fn docLine(comptime doc: []const u8) []const u8 {
    return if (doc.len == 0) "" else "  // " ++ doc ++ "\n";
}

fn specFor(comptime name: []const u8) ?usize {
    for (specs, 0..) |s, i| if (std.mem.eql(u8, s[0], name)) return i;
    return null;
}

const Decl = struct {
    class: []const u8,
    line: []const u8,
    method: marshal.Method,
};

fn methodKey(comptime class: []const u8, comptime kind: B.Kind, comptime sig: []const u8) []const u8 {
    return "raylib." ++ class ++ "." ++ (if (kind == .static) "static " else "") ++ sig;
}

fn bindFn(
    comptime class: []const u8,
    comptime kind: B.Kind,
    comptime name: []const u8,
    comptime f: anytype,
    comptime spec: S,
    comptime names: []const []const u8,
    comptime doc: []const u8,
) Decl {
    const F = @TypeOf(f);
    const sig = B.signature(name, B.arity(F, kind, spec));
    const prefix = if (kind == .static) "  foreign static " else "  foreign ";
    return .{
        .class = class,
        .line = docLine(doc) ++ prefix ++ name ++ "(" ++ B.paramList(names, F, kind, spec) ++ ")\n",
        .method = .{ .key = methodKey(class, kind, sig), .func = B.wrap(f, kind, class ++ "." ++ sig, spec) },
    };
}

/// A `T *` parameter followed by a count is an array, which must be listed in
/// `specs` (otherwise it would silently be treated as a single object).
fn looksLikeArray(comptime F: type, comptime spec: S, comptime names: []const []const u8) ?[]const u8 {
    const params = @typeInfo(F).@"fn".params;
    if (names.len != params.len) return null;
    for (params, 0..) |p, i| {
        const P = p.type.?;
        if (@typeInfo(P) != .pointer or P == [*c]const u8 or i + 1 >= names.len) continue;
        if (std.mem.indexOfScalar(usize, spec.out, i + 1) != null) continue;
        const next = names[i + 1];
        const counted = std.mem.indexOf(u8, next, "ount") != null or std.mem.eql(u8, next, "instances");
        if (!counted) continue;
        for (spec.arrays) |a| {
            if (a[0] == i) break;
        } else return std.fmt.comptimePrint("param {d} ({s}) is followed by {s}: add it to `arrays`", .{ i, names[i], next });
    }
    return null;
}

const decls: []const Decl = blk: {
    @setEvalBranchQuota(50_000_000);
    var out: []const Decl = &.{};
    var problems: []const u8 = "";

    for (api) |func| {
        const wren_name = marshal.wrenName(func.name);
        if (specFor(func.name)) |si| {
            const value = specs[si][1];
            const V = @TypeOf(value);
            if (V == S) {
                if (value.exclude != null) continue;
                const f = @field(r, func.name);
                if (B.unsupported(@TypeOf(f), value)) |why|
                    problems = problems ++ "\n  " ++ func.name ++ ": " ++ why;
                if (looksLikeArray(@TypeOf(f), value, func.params)) |why|
                    problems = problems ++ "\n  " ++ func.name ++ ": " ++ why;
                out = out ++ &[_]Decl{bindFn("Raylib", .static, wren_name, f, value, func.params, func.doc)};
            } else if (V == Raw) {
                const sig = B.signature(wren_name, std.mem.count(u8, value.params, ",") + 1);
                out = out ++ &[_]Decl{.{
                    .class = "Raylib",
                    .line = docLine(func.doc) ++ "  foreign static " ++ wren_name ++ "(" ++ value.params ++ ")\n",
                    .method = .{ .key = methodKey("Raylib", .static, sig), .func = value.func },
                }};
            } else {
                // A Zig replacement for the C function.
                out = out ++ &[_]Decl{bindFn("Raylib", .static, wren_name, value, .{}, func.params, func.doc)};
            }
            continue;
        }

        if (!@hasDecl(r, func.name)) {
            problems = problems ++ "\n  " ++ func.name ++ ": not found by translate-c";
            continue;
        }
        const f = @field(r, func.name);
        if (B.unsupported(@TypeOf(f), .{})) |why| {
            problems = problems ++ "\n  " ++ func.name ++ ": " ++ why;
            continue;
        }
        if (looksLikeArray(@TypeOf(f), .{}, func.params)) |why| {
            problems = problems ++ "\n  " ++ func.name ++ ": " ++ why;
            continue;
        }
        out = out ++ &[_]Decl{bindFn("Raylib", .static, wren_name, f, .{}, func.params, func.doc)};
    }

    // Specs for functions raylib no longer has would silently do nothing.
    for (specs) |s| {
        if (!findFunction(s[0]))
            problems = problems ++ "\n  " ++ s[0] ++ ": listed in `specs` but not in raylib.h";
    }

    if (problems.len != 0)
        @compileError("raylib functions need an entry in raylib_api.zig `specs`:" ++ problems);

    for (extras) |e| {
        out = out ++ &[_]Decl{bindFn(e[0], e[1], e[2], e[3], .{}, &.{}, "")};
    }

    // Field accessors.
    for (classes) |c| {
        for (@typeInfo(c.T).@"struct".fields) |field| {
            if (!B.fieldReadable(field.type)) continue;
            out = out ++ &[_]Decl{.{
                .class = c.name,
                .line = "  foreign " ++ field.name ++ "\n",
                .method = .{ .key = methodKey(c.name, .method, field.name), .func = B.getter(c.T, field.name) },
            }};
            if (!B.fieldWritable(field.type)) continue;
            out = out ++ &[_]Decl{.{
                .class = c.name,
                .line = "  foreign " ++ field.name ++ "=(value)\n",
                .method = .{ .key = methodKey(c.name, .method, field.name ++ "=(_)"), .func = B.setter(c.T, field.name) },
            }};
        }
    }

    const final = out;
    break :blk final;
};

/// Foreign method bindings for the module.
pub const methods: []const marshal.Method = blk: {
    var out: [decls.len]marshal.Method = undefined;
    for (decls, &out) |d, *m| m.* = d.method;
    const final = out;
    break :blk &final;
};

/// Foreign class allocators for the module.
pub const foreign_classes: []const marshal.Class = blk: {
    var out: [classes.len]marshal.Class = undefined;
    for (classes, &out) |c, *fc| fc.* = .{ .key = "raylib." ++ c.name, .allocate = B.allocator(c.T) };
    const final = out;
    break :blk &final;
};

fn classLines(comptime class: []const u8) []const []const u8 {
    var lines: []const []const u8 = &.{};
    for (decls) |d| {
        if (std.mem.eql(u8, d.class, class)) lines = lines ++ &[_][]const u8{d.line};
    }
    return lines;
}

fn classBody(comptime class: []const u8) []const u8 {
    for (class_bodies) |b| if (std.mem.eql(u8, b[0], class)) return b[1];
    return "";
}

fn constructors(comptime T: type) []const u8 {
    const fields = @typeInfo(T).@"struct".fields;
    var s: []const u8 = "  construct new() {}\n";
    if (B.fullConstructor(T) and fields.len <= 16) {
        s = s ++ "  construct new(";
        for (fields, 0..) |f, i| s = s ++ (if (i == 0) "" else ", ") ++ f.name;
        s = s ++ ") {}\n";
    }
    return s;
}

fn toStringMethod(comptime name: []const u8, comptime T: type) []const u8 {
    var s: []const u8 = "  toString { \"" ++ name ++ "(";
    var first = true;
    for (@typeInfo(T).@"struct".fields) |f| {
        if (!B.fieldReadable(f.type)) continue;
        s = s ++ (if (first) "" else ", ") ++ f.name ++ ": %(" ++ f.name ++ ")";
        first = false;
    }
    return s ++ ")\" }\n";
}

/// The Wren source of the `raylib` module.
pub const source: [:0]const u8 = blk: {
    @setEvalBranchQuota(50_000_000);
    var parts: []const []const u8 = &.{"// Generated from raylib.h by src/bindings/raylib_api.zig.\n\nclass Raylib {\n"};
    parts = parts ++ classLines("Raylib") ++ &[_][]const u8{"}\n"};

    for (classes) |c| {
        parts = parts ++ &[_][]const u8{
            "\nforeign class " ++ c.name ++ " {\n",
            constructors(c.T),
        };
        parts = parts ++ classLines(c.name);
        parts = parts ++ &[_][]const u8{ toStringMethod(c.name, c.T), classBody(c.name), "}\n" };
    }

    parts = parts ++ &[_][]const u8{"\n"};
    for (class_aliases) |a| parts = parts ++ &[_][]const u8{"var " ++ a[0] ++ " = " ++ a[1] ++ "\n"};

    for (header_enums) |e| {
        parts = parts ++ &[_][]const u8{enumClass(e.name, e.members)};
        for (enum_aliases) |a| {
            if (std.mem.eql(u8, a[1], e.name)) parts = parts ++ &[_][]const u8{enumClass(a[0], e.members)};
        }
    }

    break :blk marshal.z(marshal.join(parts));
};

fn enumClass(comptime name: []const u8, comptime members: []const meta.Member) []const u8 {
    var s: []const u8 = "\nclass " ++ name ++ " {\n";
    for (members) |m| {
        if (!@hasDecl(r, m.name)) @compileError("enum constant " ++ m.name ++ " not found by translate-c");
        const doc = if (m.doc.len == 0) "" else " // " ++ m.doc;
        s = s ++ std.fmt.comptimePrint("  static {s} {{ {d} }}{s}\n", .{ m.name, @field(r, m.name), doc });
    }
    return s ++ "}\n";
}
