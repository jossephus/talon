//! `zig build api`: writes the generated Wren modules into the directory given
//! as the first argument.

const std = @import("std");
const bindings = @import("bindings/index.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.Usage;

    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, args[1]);
    var dir = try cwd.openDir(io, args[1], .{});
    defer dir.close(io);

    var raylib_out: std.Io.Writer.Allocating = .init(arena);
    try bindings.raylib.writeSource(&raylib_out.writer);
    try dir.writeFile(io, .{ .sub_path = "raylib.wren", .data = raylib_out.written() });

    var math_out: std.Io.Writer.Allocating = .init(arena);
    try bindings.math.writeSource(&math_out.writer);
    try dir.writeFile(io, .{ .sub_path = "math.wren", .data = math_out.written() });
}
