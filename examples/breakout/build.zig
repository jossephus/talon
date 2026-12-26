const std = @import("std");
const talon = @import("talon");

// zig build run                                     native build, then run it
// zig build -Dtarget=wasm32-emscripten              web build in zig-out/www
// zig build run -Dtarget=wasm32-emscripten          web build, served locally
pub fn build(b: *std.Build) void {
    talon.addGame(b, .{
        .name = "breakout",
        .main = "main.wren",
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
        .assets = &.{"res"},
    });
}
