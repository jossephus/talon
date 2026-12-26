//! `zig build api`: writes the generated Wren modules into the directory given
//! as the first argument.

const std = @import("std");
const bindings = @import("bindings/index.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.Usage;

    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, args[1]);
    var dir = try cwd.openDir(io, args[1], .{});
    defer dir.close(io);

    try dir.writeFile(io, .{ .sub_path = "raylib.wren", .data = bindings.raylib.source });
    try dir.writeFile(io, .{ .sub_path = "math.wren", .data = bindings.math.source });
}
