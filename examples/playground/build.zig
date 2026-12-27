const std = @import("std");
const talon = @import("talon");

/// `zig build` writes the playground to zig-out/www.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{
        .default_target = .{ .cpu_arch = .wasm32, .os_tag = .emscripten },
    });
    const optimize = b.standardOptimizeOption(.{});
    if (target.result.os.tag != .emscripten) {
        b.getInstallStep().dependOn(&b.addFail("the playground only builds for -Dtarget=wasm32-emscripten").step);
        return;
    }

    const talon_dep = b.dependency("talon", .{ .target = target, .optimize = optimize });
    const web = talon.addWebApp(b, talon_dep, .{
        .name = "playground",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "talon", .module = talon_dep.module("talon") }},
        }),
        // index.html is the page; it loads shell.js.
        .out_name = "shell.html",
        .exported_functions = &.{ "_main", "_run", "_stop_game" },
        .exported_runtime_methods = &.{ "cwrap", "ccall" },
        // Models and other files the samples load, e.g.
        // `Raylib.loadModel("assets/selam.glb")`. Packed into shell.data.
        .preload = &.{"assets"},
    });

    const install = b.getInstallStep();
    install.dependOn(web.install);
    install.dependOn(&b.addInstallFile(b.path("index.html"), "www/index.html").step);
    install.dependOn(&b.addInstallDirectory(.{
        .source_dir = b.path("samples"),
        .install_dir = .{ .custom = "www" },
        .install_subdir = "samples",
    }).step);
}
