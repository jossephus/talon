//! The `talon` module: run Wren + raylib programs from Zig.
//!
//! Most projects don't import this directly; `talon.addGame` in build.zig
//! builds a game (native or web) without any Zig code.

const common = @import("common.zig");
pub const runtime = @import("runtime.zig");

pub const wren = common.wren;
pub const r = common.r;

pub const Sources = runtime.Sources;
pub const Result = runtime.Result;
pub const runFile = runtime.runFile;
pub const runEmbedded = runtime.runEmbedded;
pub const runSource = runtime.runSource;
pub const requestStop = runtime.requestStop;

const std = @import("std");

/// Deprecated: the old entry point of hand-written game build.zig files (kept
/// for examples/extend). New games use `addGame` in build.zig instead.
/// `files` must hold `@embedFile` contents (which are 0-terminated).
pub fn run(main_file: []const u8, files: std.StaticStringMap([]const u8)) !void {
    const gpa = common.allocator;
    const kvs = try gpa.alloc(struct { []const u8, [:0]const u8 }, files.keys().len);
    defer gpa.free(kvs);
    for (files.keys(), files.values(), kvs) |key, value, *kv| kv.* = .{ key, value.ptr[0..value.len :0] };
    var sources = try Sources.init(kvs, gpa);
    defer sources.deinit(gpa);
    _ = try runEmbedded(main_file, &sources);
}

test run {
    const files = std.StaticStringMap([]const u8).initComptime(.{
        .{ "main.wren", "import \"./lib/x\" for X\nX.check()" },
        .{ "lib/x.wren", "class X {\n  static check() { 1 + 1 }\n}" },
    });
    try run("main.wren", files);
}
