const std = @import("std");
const builtin = @import("builtin");
/// raylib's build.zig: its `emsdk` helpers fetch and activate emscripten.
const raylib_build = @import("raylib");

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

/// The emscripten version in the emsdk package raylib depends on
/// (`emsdk#4.0.9` in raylib's build.zig.zon).
const emsdk_version = "4.0.9";

/// raylib's "Activate EMSDK" runs `emsdk update` and then installs a newer
/// emscripten than its pinned emsdk knows. `update` downloads emsdk's HEAD over
/// the package on every build, and HEAD needs Python 3.10+ (macOS ships 3.9),
/// so web builds broke on a stock Mac and depended on the network. Instead,
/// skip `update` and install the version the pinned emsdk ships with. If
/// raylib changes these steps, nothing matches and its behaviour is kept.
fn pinRaylibEmsdk(raylib_dep: *std.Build.Dependency) void {
    const activate = raylib_dep.builder.top_level_steps.get("Activate EMSDK") orelse return;
    var visited: std.AutoHashMapUnmanaged(*std.Build.Step, void) = .empty;
    pinEmsdkSteps(raylib_dep.builder.allocator, &activate.step, &visited);
}

fn pinEmsdkSteps(gpa: std.mem.Allocator, step: *std.Build.Step, visited: *std.AutoHashMapUnmanaged(*std.Build.Step, void)) void {
    if ((visited.getOrPut(gpa, step) catch @panic("OOM")).found_existing) return;

    var i: usize = 0;
    while (i < step.dependencies.items.len) {
        const dep = step.dependencies.items[i];
        if (emsdkCommand(dep)) |command| if (std.mem.eql(u8, command, "update")) {
            _ = step.dependencies.orderedRemove(i);
            continue;
        };
        pinEmsdkSteps(gpa, dep, visited);
        i += 1;
    }

    // `emsdk install <version>` / `emsdk activate <version>`
    const run = step.cast(std.Build.Step.Run) orelse return;
    const command = emsdkCommand(step) orelse return;
    if (!std.mem.eql(u8, command, "install") and !std.mem.eql(u8, command, "activate")) return;
    if (run.argv.items.len == 3 and run.argv.items[2] == .bytes) run.argv.items[2] = .{ .bytes = emsdk_version };
}

/// "update" for a step running `<emsdk>/emsdk update`, etc.
fn emsdkCommand(step: *std.Build.Step) ?[]const u8 {
    const run = step.cast(std.Build.Step.Run) orelse return null;
    if (run.argv.items.len < 2 or run.argv.items[1] != .bytes) return null;
    const sub_path = switch (run.argv.items[0]) {
        .lazy_path => |p| switch (p.lazy_path) {
            .dependency => |d| d.sub_path,
            else => return null,
        },
        else => return null,
    };
    if (!std.mem.eql(u8, std.fs.path.stem(sub_path), "emsdk")) return null;
    return run.argv.items[1].bytes;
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

    const is_web = target.result.os.tag == .emscripten;

    const raylib_dep = if (is_web) b.dependency("raylib", .{
        .target = target,
        .optimize = optimize,
    }) else b.dependency("raylib", .{
        .target = target,
        .optimize = optimize,
        .linux_display_backend = .X11,
    });
    const raylib_lib = raylib_dep.artifact("raylib");

    // Web builds use the emsdk raylib already depends on (and activates), so
    // there is exactly one emscripten. `addWebApp` finds it through this name.
    const emsdk_include: ?std.Build.LazyPath = if (is_web) blk: {
        const emsdk = raylib_build.emsdk.path(raylib_dep.builder, "") catch @panic("emsdk");
        b.addNamedLazyPath("emsdk", emsdk);
        break :blk emsdk.path(b, "upstream/emscripten/cache/sysroot/include");
    } else null;

    const wren_lib = addWrenDep(b, target, optimize, emsdk_include);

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
    if (is_web) pinRaylibEmsdk(raylib_dep);

    if (is_web) {
        if (raylib_dep.builder.top_level_steps.get("Activate EMSDK")) |activate| {
            wren_lib.step.dependOn(&activate.step);
            wren_c.step.dependOn(&activate.step);
            raylib_c.step.dependOn(&activate.step);
        }
    }

    // translate-c drops parameter names, enum groupings and doc comments.
    // raylib publishes those in tools/rlparser/output/raylib_api.json, but its
    // package excludes tools/, so the file is vendored from the raylib commit
    // in build.zig.zon. gen_meta checks it against raylib.h and turns it into
    // `raylib_meta`.
    const gen_meta = b.addExecutable(.{
        .name = "gen-meta",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bindings/gen_meta.zig"),
            .target = b.graph.host,
            .optimize = .debug,
        }),
    });
    const gen_meta_run = b.addRunArtifact(gen_meta);
    gen_meta_run.addFileArg(b.path("src/bindings/raylib_api.json"));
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

    // The `talon` library module, used by games built with `addGame`.
    const lib = b.addModule("talon", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = c_imports,
    });
    lib.linkLibrary(wren_lib);
    lib.linkLibrary(raylib_lib);
    if (target.result.os.tag == .macos) addMacosFrameworkPaths(b, lib);
    // Old name of the module.
    b.modules.put(b.graph.arena, "tolan", lib) catch @panic("OOM");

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
    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    // Module resolution and `talon init` helpers.
    for ([_][]const u8{ "src/runtime.zig", "src/cli.zig", "src/root.zig" }) |file| {
        const unit = b.addTest(.{
            .name = std.fs.path.stem(file),
            .root_module = b.createModule(.{
                .root_source_file = b.path(file),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = c_imports,
            }),
        });
        unit.root_module.linkLibrary(wren_lib);
        unit.root_module.linkLibrary(raylib_lib);
        if (target.result.os.tag == .macos) addMacosFrameworkPaths(b, unit.root_module);
        test_step.dependOn(&b.addRunArtifact(unit).step);
    }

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

// -------------------------------------------------------------------------
// Building games. A game's build.zig (see `talon init`) is just:
//
//     const talon = @import("talon");
//     pub fn build(b: *std.Build) void {
//         talon.addGame(b, .{
//             .name = "my_game",
//             .target = b.standardTargetOptions(.{}),
//             .optimize = b.standardOptimizeOption(.{}),
//         });
//     }
// -------------------------------------------------------------------------

pub const GameOptions = struct {
    name: []const u8,
    /// The game's main Wren file, relative to the project root.
    main: []const u8 = "main.wren",
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    /// Folders the game loads files from at run time (textures, sounds...),
    /// relative to the project root. Web builds package them with the game;
    /// native builds read them from disk.
    assets: []const []const u8 = &.{},
    /// Web builds only: the HTML page around the game. Defaults to talon's.
    shell_file: ?std.Build.LazyPath = null,
    /// The name talon has in the game's build.zig.zon.
    dependency: []const u8 = "talon",
};

/// Builds a Wren game: a native executable, or a web page in `zig-out/www`
/// when the target is `wasm32-emscripten`. Every `.wren` file in the project
/// is compiled into the game. Adds a `run` step (for the web, it serves the
/// page locally).
pub fn addGame(b: *std.Build, options: GameOptions) void {
    const talon = b.dependency(options.dependency, .{
        .target = options.target,
        .optimize = options.optimize,
    });

    const root = b.createModule(.{
        .root_source_file = talon.path("src/game/main.zig"),
        .target = options.target,
        .optimize = options.optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "talon", .module = talon.module("talon") },
            .{ .name = "game", .module = embedWrenSources(b, options.main) },
        },
    });

    const run_step = b.step("run", "Run the game");

    if (options.target.result.os.tag == .emscripten) {
        const web = addWebApp(b, talon, .{
            .name = options.name,
            .root_module = root,
            .shell_file = options.shell_file orelse talon.path("src/web/shell.html"),
            .preload = options.assets,
        });
        b.getInstallStep().dependOn(web.install);

        const emrun = b.addRunFile(talon.namedLazyPath("emsdk").path(b, switch (builtin.os.tag) {
            .windows => "upstream/emscripten/emrun.bat",
            else => "upstream/emscripten/emrun",
        }));
        emrun.addFileArg(b.graph.path(.install_prefix, "www/index.html"));
        emrun.step.dependOn(b.getInstallStep());
        run_step.dependOn(&emrun.step);
    } else {
        const exe = b.addExecutable(.{ .name = options.name, .root_module = root });
        b.installArtifact(exe);

        const run = b.addRunArtifact(exe);
        // Asset paths in the game are relative to the project root.
        run.setCwd(b.path("."));
        run.addPassthruArgs();
        run_step.dependOn(&run.step);
    }
}

pub const WebAppOptions = struct {
    name: []const u8,
    /// Must import talon's `talon` module (built for wasm32-emscripten).
    root_module: *std.Build.Module,
    /// The HTML page emscripten writes the app into. Null: emscripten's default.
    shell_file: ?std.Build.LazyPath = null,
    /// The page's name. `<stem>.js` and `<stem>.wasm` are written next to it.
    out_name: []const u8 = "index.html",
    /// Folders packaged into the browser's virtual file system, at the same path.
    preload: []const []const u8 = &.{},
    /// C functions JavaScript can call (with a leading `_`).
    exported_functions: []const []const u8 = &.{"_main"},
    /// Emscripten runtime helpers JavaScript needs, e.g. "cwrap", "ccall".
    exported_runtime_methods: []const []const u8 = &.{},
    install_dir: std.Build.InstallDir = .{ .custom = "www" },
};

pub const WebApp = struct {
    /// Installs the page, its .js and .wasm into `install_dir`.
    install: *std.Build.Step,
    /// The folder emscripten wrote them to.
    dir: std.Build.LazyPath,
};

/// Links a talon program into a web page with emscripten. `talon` is the
/// talon dependency, built for wasm32-emscripten.
pub fn addWebApp(b: *std.Build, talon: *std.Build.Dependency, options: WebAppOptions) WebApp {
    const app = b.addLibrary(.{
        .name = options.name,
        .linkage = .static,
        .root_module = options.root_module,
    });

    const emsdk = talon.namedLazyPath("emsdk");
    const emcc = b.addRunFile(emsdk.path(b, switch (builtin.os.tag) {
        .windows => "upstream/emscripten/emcc.bat",
        else => "upstream/emscripten/emcc",
    }));
    // Use emsdk's own cache, not one from the environment (e.g. a nix shell's
    // EM_CACHE built for a different emscripten version).
    emcc.removeEnvironmentVariable("EM_CACHE");

    emcc.addArtifactArg(app);
    emcc.addArtifactArg(talon.artifact("wren"));
    emcc.addArtifactArg(talon.artifact("raylib"));

    // Debug and ReleaseSafe compile wren's and raylib's C with UBSan checks;
    // `-fsanitize=undefined` links emscripten's runtime for them.
    switch (options.root_module.optimize orelse .debug) {
        .debug => emcc.addArgs(&.{ "-O0", "-g", "-fsanitize=undefined" }),
        .safe => emcc.addArgs(&.{ "-O3", "-fsanitize=undefined" }),
        .fast => emcc.addArg("-O3"),
        .small => emcc.addArg("-Oz"),
    }
    emcc.addArgs(&.{
        // raylib is built for GLES2 (its web default), which maps to WebGL1,
        // where VAOs come from OES_vertex_array_object. No FULL_ES2/ES3:
        // raylib only uses vertex buffers, and emscripten's client-side array
        // emulation throws on attribute indices plain WebGL ignores.
        "-sUSE_GLFW=3",
        "-sALLOW_MEMORY_GROWTH=1",
        // Lets Wren's `while (!Raylib.windowShouldClose())` loop run in the
        // browser: raylib yields to the page each frame.
        "-sASYNCIFY",
        b.fmt("-sEXPORTED_FUNCTIONS={s}", .{jsList(b, options.exported_functions)}),
    });
    if (options.exported_runtime_methods.len > 0) {
        emcc.addArg(b.fmt("-sEXPORTED_RUNTIME_METHODS={s}", .{jsList(b, options.exported_runtime_methods)}));
    }
    if (options.shell_file) |shell| {
        emcc.addArg("--shell-file");
        emcc.addFileArg(shell);
    }
    for (options.preload) |dir| {
        emcc.addArg("--preload-file");
        emcc.addDecoratedDirectoryArg("", b.path(dir), b.fmt("@{s}", .{dir}));
    }

    emcc.addArg("-o");
    const page = emcc.addOutputFileArg(options.out_name);

    const install = b.addInstallDirectory(.{
        .source_dir = page.dirname(),
        .install_dir = options.install_dir,
        .install_subdir = "",
    });
    return .{ .install = &install.step, .dir = page.dirname() };
}

fn jsList(b: *std.Build, items: []const []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    out.append(b.allocator, '[') catch @panic("OOM");
    for (items, 0..) |item, i| {
        if (i > 0) out.append(b.allocator, ',') catch @panic("OOM");
        out.print(b.allocator, "'{s}'", .{item}) catch @panic("OOM");
    }
    out.append(b.allocator, ']') catch @panic("OOM");
    return out.items;
}

/// A module with every `.wren` file in the project, for `src/game/main.zig`:
///
///     pub const main = "main.wren";
///     pub const files = .{ .{ "main.wren", @embedFile("wren/main.wren") }, ... };
fn embedWrenSources(b: *std.Build, main_file: []const u8) *std.Build.Module {
    const files = b.addWriteFiles();
    var source: std.ArrayList(u8) = .empty;
    const gpa = b.allocator;

    const main_path = if (std.mem.startsWith(u8, main_file, "./")) main_file[2..] else main_file;
    source.print(gpa, "pub const main = \"{f}\";\npub const files = .{{\n", .{std.zig.fmtString(main_path)}) catch @panic("OOM");

    var found_main = false;
    for (findWrenFiles(b)) |path| {
        if (std.mem.eql(u8, path, main_path)) found_main = true;
        const embedded = b.fmt("wren/{s}", .{path});
        _ = files.addCopyFile(b.path(path), embedded);
        source.print(gpa, "    .{{ \"{f}\", @embedFile(\"{f}\") }},\n", .{
            std.zig.fmtString(path),
            std.zig.fmtString(embedded),
        }) catch @panic("OOM");
    }
    source.appendSlice(gpa, "};\n") catch @panic("OOM");
    if (!found_main) std.debug.panic("talon.addGame: main file {s} not found in the project", .{main_path});

    return b.createModule(.{ .root_source_file = files.add("game.zig", source.items) });
}

/// Every `.wren` file under the project root, relative to it with `/`
/// separators. Skips hidden folders, zig-out and zig-pkg.
fn findWrenFiles(b: *std.Build) []const []const u8 {
    const io = b.graph.io;
    var found: std.ArrayList([]const u8) = .empty;
    const root = if (b.root.sub_path.len == 0) "." else b.root.sub_path;
    var dir = b.root.root_dir.handle.openDir(io, root, .{ .iterate = true }) catch |err|
        std.debug.panic("talon.addGame: can't open the project folder: {s}", .{@errorName(err)});
    defer dir.close(io);

    var walker = dir.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    while (walker.next(io) catch |err| std.debug.panic("talon.addGame: {s}", .{@errorName(err)})) |entry| {
        if (entry.kind == .directory) {
            const skip = entry.basename[0] == '.' or
                std.mem.eql(u8, entry.basename, "zig-out") or
                std.mem.eql(u8, entry.basename, "zig-pkg");
            if (skip) walker.leave(io);
            continue;
        }
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".wren")) continue;
        const path = b.allocator.dupe(u8, entry.path) catch @panic("OOM");
        std.mem.replaceScalar(u8, path, '\\', '/');
        found.append(b.allocator, path) catch @panic("OOM");
    }
    std.mem.sort([]const u8, found.items, {}, struct {
        fn lessThan(_: void, l: []const u8, r: []const u8) bool {
            return std.mem.lessThan(u8, l, r);
        }
    }.lessThan);
    return found.items;
}
