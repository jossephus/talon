const std = @import("std");
const builtin = @import("builtin");

fn addAssets(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const assets = [_][]const u8{};

    for (assets) |asset| {
        exe.root_module.addAnonymousImport(asset, .{ .root_source_file = b.path(asset) });
    }
}

fn addWrenDep(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.Optimize, emsdk_include: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const upstream = b.dependency("wren", .{});

    const wren_lib = b.addLibrary(.{
        .name = "wren",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    wren_lib.root_module.addIncludePath(upstream.path("src/include"));
    wren_lib.root_module.addIncludePath(upstream.path("src/vm"));
    wren_lib.root_module.addIncludePath(upstream.path("src/optional"));

    wren_lib.root_module.addCSourceFiles(.{ .root = upstream.path("src/vm"), .files = &.{
        "wren_compiler.c",
        "wren_core.c",
        "wren_debug.c",
        "wren_primitive.c",
        "wren_utils.c",
        "wren_value.c",
        "wren_vm.c",
    } });

    wren_lib.root_module.addCSourceFiles(.{ .root = upstream.path("src/optional"), .files = &.{
        "wren_opt_meta.c",
        "wren_opt_random.c",
    } });

    wren_lib.installHeadersDirectory(upstream.path("src/include"), "", .{
        .include_extensions = &.{
            "wren.h",
        },
    });

    if (emsdk_include) |inc| wren_lib.root_module.addIncludePath(inc);

    b.installArtifact(wren_lib);
    return wren_lib;
}

/// raylib links the macOS frameworks but only adds their search paths to its own
/// module, so anything that links raylib on macOS needs them as well.
fn addMacosFrameworkPaths(b: *std.Build, mod: *std.Build.Module) void {
    const dep = b.lazyDependency("xcode_frameworks", .{}) orelse return;
    mod.addSystemFrameworkPath(dep.path("Frameworks"));
    mod.addSystemIncludePath(dep.path("include"));
    mod.addLibraryPath(dep.path("lib"));
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const emsdk_include: ?std.Build.LazyPath = if (target.result.cpu.arch.isWasm())
        b.dependency("emsdk", .{}).path("upstream/emscripten/cache/sysroot/include")
    else
        null;

    const wren_lib = addWrenDep(b, target, optimize, emsdk_include);

    const raylib_dep = if (target.result.cpu.arch.isWasm()) b.dependency("raylib", .{
        .target = target,
        .optimize = optimize,
        .rmodels = false,
    }) else b.dependency("raylib", .{
        .target = target,
        .optimize = optimize,
        .linux_display_backend = .X11,
    });

    const raylib_lib = raylib_dep.artifact("raylib");

    // C bindings. `@cImport` was removed in Zig 0.17, so headers are translated here.
    const wren_c = b.addTranslateC(.{
        .root_source_file = b.path("src/c/wren.h"),
        .target = target,
        .optimize = optimize,
    });
    wren_c.addIncludePath(b.dependency("wren", .{}).path("src/include"));
    if (emsdk_include) |inc| wren_c.addSystemIncludePath(inc);
    const wren_c_mod = wren_c.createModule();

    const raylib_c = b.addTranslateC(.{
        .root_source_file = b.path("src/c/raylib.h"),
        .target = target,
        .optimize = optimize,
    });
    raylib_c.addIncludePath(raylib_dep.path("src"));
    if (emsdk_include) |inc| raylib_c.addSystemIncludePath(inc);
    const raylib_c_mod = raylib_c.createModule();

    // raylib's build installs and activates emsdk ("Activate EMSDK"), which
    // populates the sysroot headers. Wait for it rather than activating a second
    // (conflicting) emsdk version in the same package directory.
    if (target.result.cpu.arch.isWasm()) {
        if (raylib_dep.builder.top_level_steps.get("Activate EMSDK")) |activate| {
            wren_lib.step.dependOn(&activate.step);
            wren_c.step.dependOn(&activate.step);
            raylib_c.step.dependOn(&activate.step);
        }
    }

    // translate-c drops parameter names, enum groupings and doc comments, so
    // raylib.h is also parsed at build time via Zig's bundled Clang AST dump
    // into `raylib_meta` (see src/bindings/gen_meta.zig).
    const clang_ast = b.addSystemCommand(&.{
        b.graph.zig_exe,
        "clang",
        "-x",
        "c",
        "-Xclang",
        "-ast-dump=json",
        "-fsyntax-only",
        "-isystem",
    });
    clang_ast.addDirectoryArg(.{ .cwd_relative = b.pathJoin(&.{ b.graph.zig_lib_directory.path.?, "include" }) });
    clang_ast.addFileArg(raylib_dep.path("src/raylib.h"));
    const raylib_ast_json = clang_ast.captureStdOut(.{});

    const gen_meta = b.addExecutable(.{
        .name = "gen-meta",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bindings/gen_meta.zig"),
            .target = b.graph.host,
            .optimize = .debug,
        }),
    });
    const gen_meta_run = b.addRunArtifact(gen_meta);
    gen_meta_run.addFileArg(raylib_ast_json);
    gen_meta_run.addFileArg(raylib_dep.path("src/raylib.h"));
    const raylib_meta_mod = b.createModule(.{
        .root_source_file = gen_meta_run.addOutputFileArg("raylib_meta.zig"),
    });

    const c_imports: []const std.Build.Module.Import = &.{
        .{ .name = "wren_c", .module = wren_c_mod },
        .{ .name = "raylib_c", .module = raylib_c_mod },
        .{ .name = "raylib_meta", .module = raylib_meta_mod },
    };

    const exe = b.addExecutable(.{
        .name = "talon",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = c_imports,
        }),
    });

    exe.root_module.linkLibrary(wren_lib);
    exe.root_module.linkLibrary(raylib_lib);
    if (target.result.os.tag == .macos) {
        addMacosFrameworkPaths(b, exe.root_module);
        // The hot-reload watcher uses FSEvents.
        exe.root_module.linkFramework("CoreServices", .{});
    }

    const lib = b.addModule("tolan", .{
        .root_source_file = b.path("src/root.zig"),
        .imports = c_imports,
    });

    lib.linkLibrary(wren_lib);
    lib.linkLibrary(raylib_lib);
    if (emsdk_include) |inc| lib.addIncludePath(inc);

    const libWasm = b.addModule("tolan-wasm", .{
        .root_source_file = b.path("src/root-wasm.zig"),
        .imports = c_imports,
    });

    libWasm.linkLibrary(wren_lib);
    libWasm.linkLibrary(raylib_lib);
    if (emsdk_include) |inc| libWasm.addIncludePath(inc);

    const c_exe_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
    });
    const c_exe = b.addExecutable(.{
        .name = "sample_c",
        .root_module = c_exe_mod,
    });
    c_exe.root_module.addCSourceFiles(.{
        .root = b.path("src/"),
        .files = &.{"main.c"},
    });
    c_exe.root_module.linkLibrary(wren_lib);
    c_exe.root_module.linkLibrary(raylib_lib);
    if (target.result.os.tag == .macos) addMacosFrameworkPaths(b, c_exe.root_module);
    const c_sample_step = b.step("sample", "Generate raylib bindings");
    const sample_run = b.addRunArtifact(c_exe);
    c_sample_step.dependOn(&sample_run.step);

    // `zig build check`: type-check without linking, so code for other targets
    // (e.g. the Linux/Windows file watchers) can be checked from any host.
    const check_obj = b.addObject(.{
        .name = "talon-check",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = c_imports,
        }),
    });
    const check_step = b.step("check", "Type-check Talon without linking");
    check_step.dependOn(&check_obj.step);

    b.installArtifact(exe);
    b.installArtifact(raylib_lib);

    const run_cmd = b.addRunArtifact(exe);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const run_abc_step = b.step("breakout", "Run the executable with abc.txt");

    const run_abc = b.addRunArtifact(exe);
    run_abc.setCwd(b.path("examples/breakout"));
    run_abc.addArg("./main.wren");

    run_abc_step.dependOn(&run_abc.step);

    // `zig build test`: binds every foreign method in a real Wren VM and runs
    // the binding tests. Needs no window.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bindings_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = c_imports,
        }),
    });
    tests.root_module.linkLibrary(wren_lib);
    tests.root_module.linkLibrary(raylib_lib);
    if (target.result.os.tag == .macos) addMacosFrameworkPaths(b, tests.root_module);
    const test_step = b.step("test", "Run the binding tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    // `zig build api`: writes the generated Wren modules to zig-out/api, for
    // reading or editor tooling.
    const api_dump = b.addExecutable(.{
        .name = "dump-api",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/dump_api.zig"),
            .target = target,
            .optimize = optimize,
            .imports = c_imports,
            .link_libc = true,
        }),
    });
    api_dump.root_module.linkLibrary(wren_lib);
    api_dump.root_module.linkLibrary(raylib_lib);
    if (target.result.os.tag == .macos) addMacosFrameworkPaths(b, api_dump.root_module);
    const api_run = b.addRunArtifact(api_dump);
    const api_dir = api_run.addOutputDirectoryArg("api");
    const api_step = b.step("api", "Write the generated Wren modules to zig-out/api");
    api_step.dependOn(&b.addInstallDirectory(.{ .source_dir = api_dir, .install_dir = .prefix, .install_subdir = "api" }).step);
}
