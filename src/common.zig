const std = @import("std");
const builtin = @import("builtin");
// C headers are translated in build.zig (`@cImport` was removed in Zig 0.17).
pub const wren = @import("wren_c");
pub const r = @import("raylib_c");

/// Minimal Win32 declarations for loading foreign methods from DLLs.
const win32 = struct {
    pub const HMODULE = ?*anyopaque;
    pub extern "kernel32" fn GetModuleHandleA(lpModuleName: ?[*:0]const u8) callconv(.winapi) HMODULE;
    pub extern "kernel32" fn LoadLibraryA(lpLibFileName: [*:0]const u8) callconv(.winapi) HMODULE;
    pub extern "kernel32" fn GetProcAddress(hModule: HMODULE, lpProcName: [*:0]const u8) callconv(.winapi) ?*anyopaque;
};

/// The `Io` implementation used by Wren callbacks (which have no context
/// parameter). `main` sets this from `std.process.Init`; library users that
/// never set it get a single-threaded default.
pub var io_instance: ?std.Io = null;

pub fn io() std.Io {
    return io_instance orelse std.Io.Threaded.global_single_threaded.io();
}

pub const WrenForeignMethodFn = fn (?*wren.WrenVM) callconv(.c) void;

const Bindings = @import("bindings/index.zig");

const raylib = @embedFile("bindings/raylib.wren");
const builtinWren = @embedFile("bindings/builtin.wren");
const math = @embedFile("bindings/math.wren");
const embed = @embedFile("bindings/embed.wren");

pub const allocator = if (builtin.target.cpu.arch.isWasm()) std.heap.wasm_allocator else std.heap.c_allocator;

//var map = std.StringHashMap(*const fn (?*wren.WrenVM) callconv(.c) void).init(
//allocator,
//);

const ForeignFunctionMap = struct {
    name: []const u8,
    bind_name: []const u8,
};
var map = std.StringHashMap(ForeignFunctionMap).init(
    allocator,
);

const Handle = ?*anyopaque;
var main_program_handle: Handle = null;

pub fn initDynamicSymbolHandling() void {
    if (builtin.os.tag == .windows) {
        // On Windows, get a handle to the .exe instance.
        // The 'A' stands for ANSI (char*), which matches our []const u8 strings.
        main_program_handle = win32.GetModuleHandleA(null);
    } else {
        // On POSIX, a null path gives a handle to the global symbol namespace.
        main_program_handle = std.c.dlopen(null, .{ .LAZY = true });
    }

    if (main_program_handle == null) {
        std.log.err("DynamicSymbols: Could not get a handle to the main program.", .{});
    }
}

pub fn bindForiegnClass(vm: ?*wren.WrenVM, module: [*c]const u8, className: [*c]const u8) callconv(.c) wren.WrenForeignClassMethods {
    _ = .{ vm, module, className };
    var methods: wren.WrenForeignClassMethods = .{
        .allocate = null,
        .finalize = null,
    };

    const mod = std.mem.span(module);
    const class = std.mem.span(className);

    const name = std.mem.concat(allocator, u8, &[_][]const u8{
        mod, ".", class,
    }) catch unreachable;

    const foreign_class_binding = Bindings.ForeignClassBindings.get(name) orelse null;

    if (foreign_class_binding) |binding| {
        methods.allocate = binding.allocate;
        methods.finalize = finalize_binding_foreign_classes;
    }

    return methods;
}

pub fn bindForeignMethod(vm: ?*wren.WrenVM, module: [*c]const u8, className: [*c]const u8, isStatic: bool, signature: [*c]const u8) callconv(.c) ?*const Bindings.WrenForeignMethodFn {
    _ = .{ vm, module, className, isStatic, signature };

    const mod = std.mem.span(module);
    const class = std.mem.span(className);
    const sign = std.mem.span(signature);

    const name = std.mem.concat(allocator, u8, &[_][]const u8{
        mod, ".", class, ".", sign,
    }) catch unreachable;

    defer allocator.free(name);

    const binding_method = Bindings.ForeignMethodBindings.get(name) orelse null;

    if (binding_method) |method| {
        return method;
    }

    const foreignFunctionName = std.mem.concat(allocator, u8, &[_][]const u8{
        class, ".", sign,
    }) catch unreachable;

    defer allocator.free(foreignFunctionName);

    // Lets check if it is loaded dynamically
    const load_method = map.get(foreignFunctionName) orelse null;

    if (load_method) |method| {
        if (builtin.os.tag == .windows) {
            const libname = method.name;

            const handle = win32.LoadLibraryA(@ptrCast(libname.ptr));
            if (handle == null) {
                std.debug.print("Failed to load DLL: {s}\n", .{libname});
                return null;
            }

            const symbol_name = method.bind_name;
            const add_fn_ptr = win32.GetProcAddress(handle, @ptrCast(symbol_name.ptr));

            if (add_fn_ptr == null) {
                std.debug.print("Failed to find symbol: {s}\n", .{symbol_name});
                return null;
            }

            return @ptrFromInt(@intFromPtr(add_fn_ptr));

            //std.debug.print("Load method: {s} \n", .{method});
            //const proc = c.GetProcAddress(main_program_handle, method.ptr);
            //std.debug.print("Proc is {any}", .{proc});
            //return @ptrFromInt(@intFromPtr(proc));
        } else {
            return @ptrFromInt(@intFromPtr(std.c.dlsym(main_program_handle, @ptrCast(method.bind_name.ptr))));
        }

        //return method;
    }

    std.debug.print("Module {s}\n", .{mod});
    std.log.err("Could not find binding for .{s}", .{name});

    return null;
}

pub fn writeFn(vm: ?*wren.WrenVM, text: [*c]const u8) callconv(.c) void {
    _ = vm;
    std.debug.print("{s}", .{text});
}

pub fn errorFn(
    vm: ?*wren.WrenVM,
    errorType: wren.WrenErrorType,
    module: [*c]const u8,
    line: c_int,
    msg: [*c]const u8,
) callconv(.c) void {
    _ = vm;
    switch (errorType) {
        wren.WREN_ERROR_COMPILE => {
            std.debug.print("[{s} line {d}] [Error] {s}\n", .{ module, line, msg });
        },
        wren.WREN_ERROR_STACK_TRACE => {
            std.debug.print("[{s} line {d}] in {s}\n", .{ module, line, msg });
        },
        wren.WREN_ERROR_RUNTIME => {
            std.debug.print("[Runtime Error] {s}\n", .{msg});
        },
        else => {},
    }
}

pub fn loadModuleComplete(vm: ?*wren.WrenVM, name: [*c]const u8, result: wren.WrenLoadModuleResult) callconv(.c) void {
    _ = .{ vm, name };
    if (result.source == null) return;
}

pub fn loadBuiltinModule(name: [*c]const u8) callconv(.c) wren.WrenLoadModuleResult {
    if (std.mem.eql(u8, "raylib", std.mem.span(name))) {
        return .{
            .source = raylib,
            .onComplete = loadModuleComplete,
        };
    }

    if (std.mem.eql(u8, "builtin", std.mem.span(name))) {
        return .{
            .source = builtinWren,
            .onComplete = loadModuleComplete,
        };
    }

    if (std.mem.eql(u8, "math", std.mem.span(name))) {
        return .{
            .source = math,
            .onComplete = loadModuleComplete,
        };
    }

    if (std.mem.eql(u8, "embed", std.mem.span(name))) {
        return .{
            .source = embed,
            .onComplete = loadModuleComplete,
        };
    }

    return .{
        .source = null,
        .onComplete = null,
    };
}

pub fn loadModule(vm: ?*wren.WrenVM, name: [*c]const u8) callconv(.c) wren.WrenLoadModuleResult {
    _ = .{ vm, name };
    const mod = std.mem.span(name);

    if (!std.fs.path.isAbsolute(mod) and !isRelative(mod)) {
        return loadBuiltinModule(name);
    }

    const path = std.mem.concat(allocator, u8, &[_][]const u8{ std.mem.span(name), ".wren" }) catch return .{
        .source = null,
        .onComplete = null,
    };

    defer allocator.free(path);

    // Read the whole module. A fixed-size buffer here used to silently
    // truncate modules larger than 8KB (see issue #2).
    // `cwd().readFileAlloc` handles both relative and absolute paths.
    const script = std.Io.Dir.cwd().readFileAlloc(io(), path, allocator, .limited(max_module_size)) catch |err| {
        std.log.err("Failed to read file: {s} {s}\n", .{ @errorName(err), path });
        return .{
            .source = null,
            .onComplete = null,
        };
    };
    defer allocator.free(script);

    const source = allocator.dupeSentinel(u8, script, 0) catch return .{
        .source = null,
        .onComplete = null,
    };

    return .{
        .source = source,
        .onComplete = freeModuleSource,
    };
}

pub const max_module_size = 64 * 1024 * 1024;

/// onComplete callback for modules whose source was heap-allocated with `allocator`.
/// Wren is done with the source once this is called.
pub fn freeModuleSource(vm: ?*wren.WrenVM, name: [*c]const u8, result: wren.WrenLoadModuleResult) callconv(.c) void {
    _ = .{ vm, name };
    if (result.source == null) return;
    const source: [*:0]const u8 = @ptrCast(result.source);
    allocator.free(std.mem.span(source));
}

pub fn isRelative(path: []const u8) bool {
    if (path.len < 2) {
        return false;
    }

    if (path[0] == '.' and std.fs.path.isSep(path[1])) {
        return true;
    }

    if (path.len >= 3 and path[0] == '.' and path[1] == '.' and std.fs.path.isSep(path[2])) {
        return true;
    }

    return false;
}

pub fn resolveModule(vm: ?*wren.WrenVM, importer: [*c]const u8, module: [*c]const u8) callconv(.c) ?[*:0]const u8 {
    _ = .{ importer, module, vm };
    const imp = std.mem.span(importer);
    const mod = std.mem.span(module);

    if (!std.fs.path.isAbsolute(mod) and !isRelative(mod)) {
        return module;
    }

    // TODO: There is a lot of noise here
    if (isRelative(mod)) {
        const resolved =
            std.fs.path.resolveAllocPosix(allocator, &[_][]const u8{
                std.fs.path.dirname(imp) orelse ".",
                mod,
            }) catch return null;

        const final = if (std.mem.startsWith(u8, resolved, "." ++ std.fs.path.sep_str)) resolved else std.mem.concat(allocator, u8, &[_][]const u8{ ".", "/", resolved }) catch |err| {
            std.log.err("Failed to open file: {s} \n", .{@errorName(err)});
            return null;
        };

        std.debug.print("Importer {s}\n", .{final});
        const path = allocator.dupeSentinel(u8, resolved, 0) catch |err| {
            std.log.err("Failed to open file: {s}\n", .{@errorName(err)});
            return null;
        };
        _ = path;
        return module;
    }
    return module;
}

pub fn finalize_binding_foreign_classes(data: ?*anyopaque) callconv(.c) void {
    // TODO: we are using the same finlizer for everyone, this will be changed if i ever get any usecase
    // to use finalizer for
    _ = .{data};
}

pub fn wren_load_foreign_function(vm: ?*wren.WrenVM) callconv(.c) void {
    _ = .{vm};

    const @"1" = std.mem.span(wren.wrenGetSlotString(vm, 1)); // Shared Object File
    const @"2" = std.mem.span(wren.wrenGetSlotString(vm, 2)); // C function names
    const @"3" = std.mem.span(wren.wrenGetSlotString(vm, 3)); // C function names

    map.put(@"1", .{
        .name = @"2",
        .bind_name = @"3",
    }) catch unreachable;
}
