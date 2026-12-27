//! Runs Wren programs. This is the one place that sets up a VM; the CLI, hot
//! reload, built games and the web playground all go through it.
//!
//! Module names:
//! - `"raylib"`, `"math"`, ... (no `./`, `../` or leading `/`) are built-in
//!   modules from `common.loadBuiltinModule`.
//! - Anything else is a user module. It is resolved against the importing
//!   module, so `import "./ball"` from `./game/main` loads `./game/ball.wren`.
//!   User module names always start with `./`, `../` or `/`.
//!
//! User modules are looked up in the embedded files first (when the program
//! was built with them), then on the file system.

const std = @import("std");
const builtin = @import("builtin");
const common = @import("common.zig");
const wren = common.wren;

const allocator = common.allocator;

/// Wren sources compiled into a game, keyed by path relative to the project
/// root with `/` separators (e.g. `"main.wren"`, `"src/ball.wren"`).
pub const Sources = std.StaticStringMap([:0]const u8);

pub const Result = enum { success, compile_error, runtime_error };

/// Passed to Wren callbacks through the VM's user data.
const Context = struct {
    embedded: ?*const Sources,
};

/// Asks a running program to stop: `Raylib.windowShouldClose()` and
/// `Build.shouldStop()` return true until the next program starts.
/// Used by hot reload and the web playground's Stop button.
pub fn requestStop() void {
    common.stop_requested.store(true, .release);
}

/// Runs the Wren file at `path`, loading its imports from the file system.
pub fn runFile(path: []const u8) !Result {
    const contents = try std.Io.Dir.cwd().readFileAlloc(common.io(), path, allocator, .limited(common.max_module_size));
    defer allocator.free(contents);
    const source = try allocator.dupeSentinel(u8, contents, 0);
    defer allocator.free(source);
    return runSource(path, source, null);
}

/// Runs `main_path` from `files`, loading its imports from `files` first.
pub fn runEmbedded(main_path: []const u8, files: *const Sources) !Result {
    const source = files.get(embeddedKey(main_path)) orelse {
        std.log.err("main module {s} is not among the embedded files", .{main_path});
        return error.ModuleNotFound;
    };
    return runSource(main_path, source, files);
}

/// Runs `source` as the main module. `path` names it (and is where its
/// relative imports are resolved from); a trailing `.wren` is dropped.
pub fn runSource(path: []const u8, source: [:0]const u8, embedded: ?*const Sources) !Result {
    common.stop_requested.store(false, .release);
    if (!builtin.cpu.arch.isWasm()) common.initDynamicSymbolHandling();

    const name = try mainModuleName(path);
    defer allocator.free(name);

    var context: Context = .{ .embedded = embedded };

    var config: wren.WrenConfiguration = undefined;
    wren.wrenInitConfiguration(&config);
    config.writeFn = common.writeFn;
    config.errorFn = common.errorFn;
    config.bindForeignClassFn = common.bindForiegnClass;
    config.bindForeignMethodFn = common.bindForeignMethod;
    config.resolveModuleFn = resolveModule;
    config.loadModuleFn = loadModule;
    config.userData = &context;

    const vm = wren.wrenNewVM(&config);
    defer wren.wrenFreeVM(vm);
    internForeignSymbols(vm);

    return switch (wren.wrenInterpret(vm, name.ptr, source.ptr)) {
        wren.WREN_RESULT_SUCCESS => .success,
        wren.WREN_RESULT_COMPILE_ERROR => .compile_error,
        else => .runtime_error,
    };
}

/// Wren looks up the `<allocate>` and `<finalize>` method symbols by a linear
/// scan of every method name in the VM, on each foreign object it creates and
/// frees (wren_vm.c: "TODO: Don't look up every time."). The symbols are added
/// when the first foreign class is declared, which is normally after the
/// raylib module has registered thousands of names, so every `Color.new` or
/// `Vector2.new` paid for thousands of string compares. Declaring a foreign
/// class right away puts both symbols just after the core library's names.
fn internForeignSymbols(vm: ?*wren.WrenVM) void {
    _ = wren.wrenInterpret(vm, "talon_internal", "foreign class TalonForeignSymbols {}");
}

/// `"main.wren"` -> `"./main"`, `"/abs/game.wren"` -> `"/abs/game"`.
fn mainModuleName(path: []const u8) ![:0]u8 {
    const stem = if (std.mem.endsWith(u8, path, ".wren")) path[0 .. path.len - ".wren".len] else path;
    if (isUserModule(stem)) return allocator.dupeSentinel(u8, stem, 0);
    return std.mem.concatWithSentinel(allocator, u8, &.{ "./", stem }, 0);
}

fn isUserModule(name: []const u8) bool {
    return std.fs.path.isAbsolute(name) or common.isRelative(name);
}

/// Embedded keys have no leading `./`.
fn embeddedKey(path: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, path, "./")) path[2..] else path;
}

fn resolveModule(vm: ?*wren.WrenVM, importer: [*c]const u8, module: [*c]const u8) callconv(.c) ?[*:0]const u8 {
    _ = vm;
    const mod = std.mem.span(module);
    if (!common.isRelative(mod)) return module;

    const importer_dir = std.fs.path.dirname(std.mem.span(importer)) orelse ".";
    const resolved = std.fs.path.resolveAllocPosix(allocator, &.{ importer_dir, mod }) catch return null;
    defer allocator.free(resolved);

    // Keep the `./` so the result is still recognised as a user module.
    const prefix = if (std.fs.path.isAbsolute(resolved) or std.mem.startsWith(u8, resolved, "..")) "" else "./";

    // Wren frees the returned name with its own allocator (libc realloc).
    const len = prefix.len + resolved.len;
    const buf: [*]u8 = @ptrCast(std.c.malloc(len + 1) orelse return null);
    @memcpy(buf[0..prefix.len], prefix);
    @memcpy(buf[prefix.len..len], resolved);
    buf[len] = 0;
    return @ptrCast(buf);
}

const not_found: wren.WrenLoadModuleResult = .{ .source = null, .onComplete = null };

fn loadModule(vm: ?*wren.WrenVM, name: [*c]const u8) callconv(.c) wren.WrenLoadModuleResult {
    const mod = std.mem.span(name);
    if (!isUserModule(mod)) return common.loadBuiltinModule(name);

    const path = std.mem.concat(allocator, u8, &.{ mod, ".wren" }) catch return not_found;
    defer allocator.free(path);

    const context: *const Context = @ptrCast(@alignCast(wren.wrenGetUserData(vm)));
    if (context.embedded) |files| {
        // Embedded sources live for the whole program; Wren needn't free them.
        if (files.get(embeddedKey(path))) |source| return .{ .source = source.ptr, .onComplete = null };
    }

    const contents = std.Io.Dir.cwd().readFileAlloc(common.io(), path, allocator, .limited(common.max_module_size)) catch |err| {
        std.log.err("failed to read module {s}: {s}", .{ path, @errorName(err) });
        return not_found;
    };
    defer allocator.free(contents);
    const source = allocator.dupeSentinel(u8, contents, 0) catch return not_found;
    return .{ .source = source.ptr, .onComplete = common.freeModuleSource };
}

test mainModuleName {
    const cases = [_][2][]const u8{
        .{ "main.wren", "./main" },
        .{ "./main.wren", "./main" },
        .{ "examples/breakout/main.wren", "./examples/breakout/main" },
        .{ "../game/main", "../game/main" },
        .{ "/abs/main.wren", "/abs/main" },
    };
    for (cases) |c| {
        const got = try mainModuleName(c[0]);
        defer allocator.free(got);
        try std.testing.expectEqualStrings(c[1], got);
    }
}

test resolveModule {
    const cases = [_][3][*:0]const u8{
        .{ "./main", "./ball", "./ball" },
        .{ "./examples/breakout/main", "./ball", "./examples/breakout/ball" },
        .{ "./examples/breakout/main", "../shared/util", "./examples/shared/util" },
        .{ "./main", "../lib/x", "../lib/x" },
        .{ "./main", "raylib", "raylib" },
    };
    for (cases) |c| {
        const got = resolveModule(null, c[0], c[1]).?;
        defer if (got != c[1]) std.c.free(@constCast(got));
        try std.testing.expectEqualStrings(std.mem.span(c[2]), std.mem.span(got));
    }
}
