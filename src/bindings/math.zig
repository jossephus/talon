//! The `math` Wren module: `Math.sin(x)` etc. Bound with the same machinery as
//! raylib, from plain Zig functions.

const std = @import("std");
const marshal = @import("marshal.zig");

fn noFree(_: ?*anyopaque) callconv(.c) void {}

const B = marshal.Binder("math", &.{}, noFree);

fn min(a: f64, b: f64) f64 {
    return @min(a, b);
}
fn max(a: f64, b: f64) f64 {
    return @max(a, b);
}
fn sin(a: f64) f64 {
    return @sin(a);
}
fn cos(a: f64) f64 {
    return @cos(a);
}
fn tan(a: f64) f64 {
    return @tan(a);
}
fn pow(a: f64, b: f64) f64 {
    return std.math.pow(f64, a, b);
}
fn exp(a: f64) f64 {
    return @exp(a);
}
fn exp2(a: f64) f64 {
    return @exp2(a);
}
fn log(a: f64) f64 {
    return @log(a);
}
fn log2(a: f64) f64 {
    return @log2(a);
}
fn log10(a: f64) f64 {
    return @log10(a);
}
fn sqrt(a: f64) f64 {
    return @sqrt(a);
}
fn abs(a: f64) f64 {
    return @abs(a);
}
fn floor(a: f64) f64 {
    return @floor(a);
}
fn ceil(a: f64) f64 {
    return @ceil(a);
}
fn trunc(a: f64) f64 {
    return @trunc(a);
}
/// Truncates toward zero (kept from the original binding; see commit "use trunc for round").
fn round(a: f64) f64 {
    return @trunc(a);
}

const functions = .{
    .{ "min", min, "a, b" },     .{ "max", max, "a, b" },   .{ "sin", sin, "a" },
    .{ "cos", cos, "a" },        .{ "tan", tan, "a" },      .{ "pow", pow, "a, b" },
    .{ "exp", exp, "a" },        .{ "exp2", exp2, "a" },    .{ "log", log, "a" },
    .{ "log2", log2, "a" },      .{ "log10", log10, "a" },  .{ "sqrt", sqrt, "a" },
    .{ "abs", abs, "a" },        .{ "floor", floor, "a" },  .{ "ceil", ceil, "a" },
    .{ "trunc", trunc, "a" },    .{ "round", round, "a" },
};

pub const methods: []const marshal.Method = blk: {
    var out: [functions.len]marshal.Method = undefined;
    for (functions, &out) |f, *m| {
        const sig = B.signature(f[0], B.arity(@TypeOf(f[1]), .static));
        m.* = .{ .key = "math.Math.static " ++ sig, .func = B.wrap(f[1], .static, "Math." ++ sig) };
    }
    const final = out;
    break :blk &final;
};

pub fn writeSource(w: *std.Io.Writer) !void {
    try w.writeAll("class Math {\n");
    inline for (functions) |f| {
        try w.print("  foreign static {s}({s})\n", .{ f[0], f[2] });
    }
    try w.writeAll("}\n");
}

pub fn allocSource(allocator: std.mem.Allocator) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try writeSource(&out.writer);
    return try allocator.dupeSentinel(u8, out.written(), 0);
}
