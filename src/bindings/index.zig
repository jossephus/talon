//! Lookup tables for every built-in foreign method and class, used by the
//! `bindForeignMethodFn` / `bindForeignClassFn` callbacks in common.zig.

const std = @import("std");
const common = @import("../common.zig");
const wren = common.wren;
const marshal = @import("marshal.zig");
const builtin_bindings = @import("builtin.zig");

pub const raylib = @import("raylib.zig").module;
pub const math = @import("math.zig");

pub const WrenForeignMethodFn = fn (?*wren.WrenVM) callconv(.c) void;

/// Hand-written bindings for the small `builtin` and `embed` modules.
const hand_written = [_]marshal.Method{
    .{ .key = "builtin.Build.static shouldStop()", .func = builtin_bindings.shouldStop },
    .{ .key = "embed.Load.static foreignFunction(_,_,_)", .func = common.wren_load_foreign_function },
};

fn methodTable(comptime lists: []const []const marshal.Method) []const struct { []const u8, marshal.ForeignMethod } {
    @setEvalBranchQuota(1_000_000);
    var len: usize = 0;
    for (lists) |l| len += l.len;
    var out: [len]struct { []const u8, marshal.ForeignMethod } = undefined;
    var i: usize = 0;
    for (lists) |l| for (l) |m| {
        out[i] = .{ m.key, m.func };
        i += 1;
    };
    const final = out;
    return &final;
}

/// Keyed by "module.Class.signature", with "static " before static signatures.
pub const ForeignMethodBindings = std.StaticStringMap(marshal.ForeignMethod).initComptime(
    methodTable(&.{ raylib.methods, math.methods, &hand_written }),
);

/// Keyed by "module.Class".
pub const ForeignClassBindings = std.StaticStringMap(marshal.ForeignMethod).initComptime(blk: {
    var out: [raylib.foreign_classes.len]struct { []const u8, marshal.ForeignMethod } = undefined;
    for (raylib.foreign_classes, &out) |c, *o| o.* = .{ c.key, c.allocate };
    const final = out;
    break :blk &final;
});
