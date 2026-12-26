//! Generic Wren <-> C/Zig marshalling, driven by comptime type reflection.
//!
//! `Binder` handles per-call marshalling: reading arguments from Wren slots,
//! type-checking them, calling a Zig or C function, and writing the return
//! value back to slot 0.
//!
//! `Module` binds a C header from Clang AST metadata (`gen_meta.zig`) and
//! translate-c types, plus a Zig `overrides` struct for functions whose C
//! signature needs slice/ownership semantics. Wren source is emitted at
//! runtime via `writeSource` / `allocSource` (no comptime string building).
//!
//! Foreign objects carry a type tag in front of the C value so passing a
//! `Color` where a `Rectangle` is expected raises a Wren runtime error
//! instead of reading the wrong memory.

const std = @import("std");
const common = @import("../common.zig");
const wren = common.wren;

pub const ForeignMethod = *const fn (?*wren.WrenVM) callconv(.c) void;

/// A foreign method binding: `key` is "module.Class.signature", with
/// "static " in front of the signature for static methods.
pub const Method = struct {
    key: []const u8,
    func: ForeignMethod,
};

/// A foreign class binding: `key` is "module.Class".
pub const Class = struct {
    key: []const u8,
    allocate: ForeignMethod,
};

/// A C struct exposed to Wren as a foreign class.
pub const ClassDef = struct {
    name: []const u8,
    T: type,
};

/// A hand-written foreign method, for rare bindings whose Wren argument types
/// are polymorphic (e.g. `setShaderValue`). `arity` is explicit.
pub const Raw = struct {
    func: ForeignMethod,
    arity: usize,
    params: []const u8,
};

/// A heap-allocated slice returned by a C library; `Binder.put` copies it into
/// Wren (as a String for bytes, or a List) and then frees `slice.ptr` with the
/// module's `freeFn`.
pub fn OwnedSlice(comptime E: type) type {
    return struct {
        pub const is_owned_slice = true;
        pub const Elem = E;
        slice: []const E,
    };
}

/// A heap-allocated NUL-terminated C string; `Binder.put` copies it into a
/// Wren String and then frees `ptr` with the module's `freeFn`.
pub const OwnedZString = struct {
    ptr: [*c]u8,
};

/// Wren keywords can't be used as parameter names.
const wren_keywords = [_][]const u8{
    "as",     "break", "class", "construct", "continue", "else", "false", "for",  "foreign", "if",
    "import", "in",    "is",    "null",      "return",   "static", "super", "this", "true",    "var",
    "while",
};

fn isKeyword(s: []const u8) bool {
    for (wren_keywords) |k| if (std.mem.eql(u8, k, s)) return true;
    return false;
}

pub fn z(comptime s: []const u8) [:0]const u8 {
    return std.fmt.comptimePrint("{s}", .{s});
}

/// "InitWindow" -> "initWindow"
pub fn wrenName(comptime c_name: []const u8) []const u8 {
    return [_]u8{std.ascii.toLower(c_name[0])} ++ c_name[1..];
}

fn isOwnedSlice(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "is_owned_slice");
}

fn isConstSlice(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .pointer and info.pointer.size == .slice and info.pointer.attrs.@"const";
}

fn returnsWrenList(comptime T: type) bool {
    if (isConstSlice(T)) {
        const E = @typeInfo(T).pointer.child;
        return E != u8 and E != i8;
    }
    if (isOwnedSlice(T)) {
        return T.Elem != u8 and T.Elem != i8;
    }
    if (@typeInfo(T) == .optional) return returnsWrenList(@typeInfo(T).optional.child);
    return false;
}

pub fn Binder(
    comptime module: []const u8,
    comptime classes: []const ClassDef,
    /// Frees memory the library handed to us (`OwnedSlice` / `OwnedZString`).
    comptime freeFn: fn (?*anyopaque) callconv(.c) void,
) type {
    return struct {
        const module_z = z(module);

        fn classIndex(comptime T: type) ?usize {
            for (classes, 0..) |c, i| if (c.T == T) return i;
            return null;
        }

        pub fn isClass(comptime T: type) bool {
            return classIndex(T) != null;
        }

        pub fn className(comptime T: type) []const u8 {
            return classes[classIndex(T).?].name;
        }

        fn tagOf(comptime T: type) u32 {
            return 0x7a10_0000 | @as(u32, classIndex(T).?);
        }

        pub fn Boxed(comptime T: type) type {
            return extern struct { tag: u32, value: T };
        }

        // ---------------------------------------------------------------
        // Type classification
        // ---------------------------------------------------------------

        /// Types that map 1:1 onto a single Wren value.
        pub fn isScalar(comptime T: type) bool {
            return switch (@typeInfo(T)) {
                .bool, .int, .float => true,
                else => isClass(T),
            };
        }

        /// Non-const pointer to a single registered struct, passed as the
        /// foreign object's storage so the callee can modify it in place
        /// (e.g. `ImageResize(Image *)`).
        fn structPtrChild(comptime T: type) ?type {
            const info = @typeInfo(T);
            if (info != .pointer) return null;
            const p = info.pointer;
            if (p.attrs.@"const" or !(p.size == .c or p.size == .one)) return null;
            return if (isClass(p.child)) p.child else null;
        }

        pub fn argSupported(comptime T: type) bool {
            if (isScalar(T) or T == [*c]const u8) return true;
            if (structPtrChild(T) != null) return true;
            if (isConstSlice(T)) return isScalar(@typeInfo(T).pointer.child);
            return false;
        }

        pub fn retSupported(comptime T: type) bool {
            if (T == void or isScalar(T) or T == [*c]const u8 or T == OwnedZString) return true;
            if (isConstSlice(T)) return isScalar(@typeInfo(T).pointer.child);
            if (isOwnedSlice(T)) return isScalar(T.Elem);
            if (@typeInfo(T) == .optional) return retSupported(@typeInfo(T).optional.child);
            return false;
        }

        fn typeName(comptime T: type) []const u8 {
            if (T == [*c]const u8 or T == [*c]u8) return "String";
            return switch (@typeInfo(T)) {
                .bool => "Bool",
                .int, .float => "Num",
                .pointer => |p| if (p.size == .slice) "List" else className(p.child),
                else => className(T),
            };
        }

        fn needsArena(comptime F: type) bool {
            for (@typeInfo(F).@"fn".param_types) |pt| {
                if (isConstSlice(pt.?)) return true;
            }
            return false;
        }

        // ---------------------------------------------------------------
        // Reading Wren slots
        // ---------------------------------------------------------------

        pub const Error = error{WrongType};

        fn slotType(vm: ?*wren.WrenVM, slot: c_int) c_uint {
            return @intCast(wren.wrenGetSlotType(vm, slot));
        }

        fn toInt(comptime T: type, d: f64) T {
            if (std.math.isNan(d)) return 0;
            const t = @trunc(d);
            const lo: f64 = @floatFromInt(std.math.minInt(T));
            const hi: f64 = @floatFromInt(std.math.maxInt(T));
            if (t <= lo) return std.math.minInt(T);
            if (t >= hi) return std.math.maxInt(T);
            return @intFromFloat(t);
        }

        pub fn foreignPtr(comptime T: type, vm: ?*wren.WrenVM, slot: c_int) Error!*T {
            if (slotType(vm, slot) != wren.WREN_TYPE_FOREIGN) return error.WrongType;
            const box: *Boxed(T) = @ptrCast(@alignCast(wren.wrenGetSlotForeign(vm, slot)));
            if (box.tag != comptime tagOf(T)) return error.WrongType;
            return &box.value;
        }

        /// Reads a single non-slice value (never allocates).
        pub fn getScalar(comptime T: type, vm: ?*wren.WrenVM, slot: c_int) Error!T {
            if (comptime T == [*c]const u8) {
                return switch (slotType(vm, slot)) {
                    wren.WREN_TYPE_STRING => wren.wrenGetSlotString(vm, slot),
                    wren.WREN_TYPE_NULL => null,
                    else => error.WrongType,
                };
            }
            if (comptime structPtrChild(T)) |C| return try foreignPtr(C, vm, slot);
            if (comptime isClass(T)) return (try foreignPtr(T, vm, slot)).*;

            return switch (@typeInfo(T)) {
                .bool => {
                    if (slotType(vm, slot) != wren.WREN_TYPE_BOOL) return error.WrongType;
                    return wren.wrenGetSlotBool(vm, slot);
                },
                .int => {
                    if (slotType(vm, slot) != wren.WREN_TYPE_NUM) return error.WrongType;
                    return toInt(T, wren.wrenGetSlotDouble(vm, slot));
                },
                .float => {
                    if (slotType(vm, slot) != wren.WREN_TYPE_NUM) return error.WrongType;
                    return @floatCast(wren.wrenGetSlotDouble(vm, slot));
                },
                else => @compileError("unsupported Wren scalar argument type " ++ @typeName(T)),
            };
        }

        /// Reads any supported argument (including `[]const E` via `arena`).
        pub fn get(comptime T: type, vm: ?*wren.WrenVM, slot: c_int, arena: std.mem.Allocator) Error!T {
            if (comptime isConstSlice(T)) {
                return try getSlice(@typeInfo(T).pointer.child, vm, slot, arena);
            }
            return try getScalar(T, vm, slot);
        }

        /// Reads a Wren List (or, for bytes, a String) into a temporary slice.
        /// `null` and empty lists give an empty slice.
        ///
        /// List elements are read through slot 0 (already consumed by the call)
        /// rather than calling `wrenEnsureSlots`, because Wren's `METHOD_FOREIGN`
        /// does not reload its cached `stackStart` if the fiber stack grows.
        pub fn getSlice(comptime E: type, vm: ?*wren.WrenVM, slot: c_int, arena: std.mem.Allocator) Error![]const E {
            switch (slotType(vm, slot)) {
                wren.WREN_TYPE_NULL => return &.{},
                wren.WREN_TYPE_STRING => if (E == u8) {
                    var len: c_int = 0;
                    const ptr = wren.wrenGetSlotBytes(vm, slot, &len);
                    return @as([*]const u8, @ptrCast(ptr))[0..@intCast(len)];
                } else return error.WrongType,
                wren.WREN_TYPE_LIST => {
                    const count: usize = @intCast(wren.wrenGetListCount(vm, slot));
                    const items = arena.alloc(E, count) catch @panic("out of memory");
                    for (items, 0..) |*item, i| {
                        wren.wrenGetListElement(vm, slot, @intCast(i), 0);
                        item.* = try getScalar(E, vm, 0);
                    }
                    return items;
                },
                else => return error.WrongType,
            }
        }

        // ---------------------------------------------------------------
        // Writing Wren slots
        // ---------------------------------------------------------------

        /// Creates a new foreign object of `T`'s class in `slot` and returns its
        /// zeroed storage. The class is looked up into `slot` itself, so no
        /// extra slot is needed.
        pub fn newForeign(comptime T: type, vm: ?*wren.WrenVM, slot: c_int) *T {
            wren.wrenGetVariable(vm, module_z, comptime z(className(T)), slot);
            const box: *Boxed(T) = @ptrCast(@alignCast(wren.wrenSetSlotNewForeign(vm, slot, slot, @sizeOf(Boxed(T)))));
            box.* = .{ .tag = comptime tagOf(T), .value = std.mem.zeroes(T) };
            return &box.value;
        }

        pub fn put(comptime T: type, vm: ?*wren.WrenVM, slot: c_int, value: T) void {
            if (comptime T == [*c]const u8) {
                if (value == null) wren.wrenSetSlotNull(vm, slot) else wren.wrenSetSlotString(vm, slot, value);
                return;
            }
            if (comptime T == OwnedZString) {
                if (value.ptr == null) {
                    wren.wrenSetSlotNull(vm, slot);
                } else {
                    wren.wrenSetSlotString(vm, slot, value.ptr);
                    freeFn(@ptrCast(value.ptr));
                }
                return;
            }
            if (comptime isConstSlice(T)) {
                putSlice(@typeInfo(T).pointer.child, vm, value);
                return;
            }
            if (comptime isOwnedSlice(T)) {
                putSlice(T.Elem, vm, value.slice);
                if (value.slice.len > 0) freeFn(@ptrCast(@constCast(value.slice.ptr)));
                return;
            }
            if (comptime isClass(T)) {
                newForeign(T, vm, slot).* = value;
                return;
            }
            switch (@typeInfo(T)) {
                .void => wren.wrenSetSlotNull(vm, slot),
                .bool => wren.wrenSetSlotBool(vm, slot, value),
                .int => wren.wrenSetSlotDouble(vm, slot, @floatFromInt(value)),
                .float => wren.wrenSetSlotDouble(vm, slot, @floatCast(value)),
                .optional => |o| if (value) |v| put(o.child, vm, slot, v) else wren.wrenSetSlotNull(vm, slot),
                else => @compileError("unsupported Wren return type " ++ @typeName(T)),
            }
        }

        /// Writes `items` to slot 0 as a String (bytes) or a List (using slot 1
        /// as scratch so we never grow the fiber stack inside `METHOD_FOREIGN`).
        fn putSlice(comptime E: type, vm: ?*wren.WrenVM, items: []const E) void {
            const slot = 0;
            const scratch = 1;
            if (E == u8 or E == i8) {
                wren.wrenSetSlotBytes(vm, slot, @ptrCast(items.ptr), items.len);
                return;
            }
            wren.wrenSetSlotNewList(vm, slot);
            for (items) |item| {
                put(E, vm, scratch, item);
                wren.wrenInsertInList(vm, slot, -1, scratch);
            }
        }

        pub fn abort(vm: ?*wren.WrenVM, comptime msg: []const u8) void {
            wren.wrenSetSlotString(vm, 0, comptime z(msg));
            wren.wrenAbortFiber(vm, 0);
        }

        // ---------------------------------------------------------------
        // Function wrappers
        // ---------------------------------------------------------------

        pub const Kind = enum { static, method };

        /// Number of Wren arguments (excluding the receiver).
        pub fn arity(comptime F: type, comptime kind: Kind) usize {
            const n = @typeInfo(F).@"fn".param_types.len;
            return if (kind == .method) n - 1 else n;
        }

        /// Wren signature, e.g. "drawText(_,_,_,_,_)".
        pub fn signature(comptime name: []const u8, comptime n: usize) []const u8 {
            var s: []const u8 = name ++ "(";
            for (0..n) |i| s = s ++ (if (i == 0) "_" else ",_");
            return s ++ ")";
        }

        /// Checks `F` can be bound directly; returns a reason if not, or null.
        pub fn unsupported(comptime F: type) ?[]const u8 {
            const info = @typeInfo(F).@"fn";
            if (info.attrs.varargs) return "varargs";
            for (info.param_types, 0..) |pt, i| {
                const P = pt.?;
                if (!argSupported(P))
                    return std.fmt.comptimePrint("param {d}: {s}", .{ i, @typeName(P) });
            }
            const R = info.return_type.?;
            if (!retSupported(R)) return "return type " ++ @typeName(R);
            return null;
        }

        /// Wraps `f` as a Wren foreign method. For `.method`, the first
        /// parameter is the receiver (`this`, slot 0).
        pub fn wrap(comptime f: anytype, comptime kind: Kind, comptime what: []const u8) ForeignMethod {
            const F = @TypeOf(f);
            const info = @typeInfo(F).@"fn";
            const R = info.return_type.?;
            const n_slots = arity(F, kind) + 1;
            if (comptime returnsWrenList(R) and n_slots < 2)
                @compileError(what ++ ": returning a List needs at least one argument slot");

            return struct {
                fn call(vm: ?*wren.WrenVM) callconv(.c) void {
                    var arena_state = if (comptime needsArena(F))
                        std.heap.ArenaAllocator.init(common.allocator)
                    else {};
                    defer if (comptime needsArena(F)) arena_state.deinit();

                    var args: std.meta.ArgsTuple(F) = undefined;
                    const first_slot: c_int = if (kind == .method) 0 else 1;

                    inline for (info.param_types, 0..) |pt, i| {
                        const P = pt.?;
                        const slot: c_int = first_slot + @as(c_int, @intCast(i));
                        if (comptime isConstSlice(P)) {
                            const E = @typeInfo(P).pointer.child;
                            args[i] = getSlice(E, vm, slot, arena_state.allocator()) catch
                                return abort(vm, comptime std.fmt.comptimePrint(
                                    "{s}: argument {d} must be a List of {s}",
                                    .{ what, slot, typeName(E) },
                                ));
                        } else {
                            args[i] = getScalar(P, vm, slot) catch
                                return abort(vm, comptime argError(what, kind, slot, P));
                        }
                    }

                    const result = @call(.auto, f, args);
                    put(R, vm, 0, result);
                }
            }.call;
        }

        fn argError(comptime what: []const u8, comptime kind: Kind, comptime slot: c_int, comptime P: type) []const u8 {
            if (kind == .method and slot == 0)
                return std.fmt.comptimePrint("{s}: receiver must be {s}", .{ what, typeName(P) });
            return std.fmt.comptimePrint("{s}: argument {d} must be {s}", .{ what, slot, typeName(P) });
        }

        // ---------------------------------------------------------------
        // Foreign classes
        // ---------------------------------------------------------------

        pub fn fieldReadable(comptime T: type) bool {
            if (isScalar(T)) return true;
            const info = @typeInfo(T);
            return info == .array and info.array.child == u8; // char name[32]
        }

        pub fn fieldWritable(comptime T: type) bool {
            return isScalar(T);
        }

        pub fn fullConstructor(comptime T: type) bool {
            const s = @typeInfo(T).@"struct";
            if (s.field_types.len == 0) return false;
            for (s.field_types) |FT| if (!fieldWritable(FT)) return false;
            return true;
        }

        pub fn allocator(comptime T: type) ForeignMethod {
            const s = @typeInfo(T).@"struct";
            return struct {
                fn allocate(vm: ?*wren.WrenVM) callconv(.c) void {
                    const argc = wren.wrenGetSlotCount(vm) - 1;
                    var value = std.mem.zeroes(T);
                    if (comptime fullConstructor(T)) {
                        if (argc == s.field_names.len) {
                            inline for (s.field_names, s.field_types, 1..) |fname, FT, slot| {
                                @field(value, fname) = getScalar(FT, vm, slot) catch
                                    return abort(vm, comptime std.fmt.comptimePrint(
                                        "{s}.new: argument {d} ({s}) must be {s}",
                                        .{ className(T), slot, fname, typeName(FT) },
                                    ));
                            }
                        }
                    }
                    const box: *Boxed(T) = @ptrCast(@alignCast(wren.wrenSetSlotNewForeign(vm, 0, 0, @sizeOf(Boxed(T)))));
                    box.* = .{ .tag = comptime tagOf(T), .value = value };
                }
            }.allocate;
        }

        pub fn getter(comptime T: type, comptime field: []const u8) ForeignMethod {
            return struct {
                fn call(vm: ?*wren.WrenVM) callconv(.c) void {
                    const self = foreignPtr(T, vm, 0) catch return abort(vm, "receiver has the wrong type");
                    const value = @field(self.*, field);
                    const F = @TypeOf(value);
                    if (@typeInfo(F) == .array) {
                        const s = std.mem.sliceTo(&value, 0);
                        wren.wrenSetSlotBytes(vm, 0, s.ptr, s.len);
                    } else {
                        put(F, vm, 0, value);
                    }
                }
            }.call;
        }

        pub fn setter(comptime T: type, comptime field: []const u8) ForeignMethod {
            return struct {
                fn call(vm: ?*wren.WrenVM) callconv(.c) void {
                    const self = foreignPtr(T, vm, 0) catch return abort(vm, "receiver has the wrong type");
                    const F = @FieldType(T, field);
                    @field(self.*, field) = getScalar(F, vm, 1) catch
                        return abort(vm, comptime std.fmt.comptimePrint(
                            "{s}.{s}=: value must be {s}",
                            .{ className(T), field, typeName(F) },
                        ));
                    wren.wrenSetSlotNull(vm, 0);
                }
            }.call;
        }
    };
}

// -------------------------------------------------------------------------
// Whole modules
// -------------------------------------------------------------------------

/// Generates a Wren module from a C header:
///
///   * every function in `meta.functions` becomes a static method on
///     `config.class` (`InitWindow` -> `Raylib.initWindow(width, height, title)`),
///   * every struct in `meta.structs` becomes a foreign class with
///     constructors, field accessors and `toString`, and every alias in
///     `meta.aliases` a module variable naming it,
///   * every enum in `meta.enums` becomes a class of constants.
///
/// `c` is the translate-c module and `meta` the module written by
/// `gen_meta.zig`. `config` holds:
///
///   * `name`, `class`: the Wren module and the class holding the functions,
///   * `free`: frees memory the library hands over (`OwnedSlice` / `OwnedZString`),
///   * `excludes`: `.{ .{ "CName", "reason" }, ... }`,
///   * `overrides`: a Zig struct type whose `pub fn <CName>` (or `pub const <CName>: Raw`)
///     replaces the C function,
///   * `extras`: `.{ .{ "Class", .static or .method, "wrenName", function }, ... }`,
///   * `class_bodies`: `.{ .{ "Class", "extra Wren code" }, ... }`,
///   * `enum_aliases`: `.{ .{ "NewName", "EnumName" }, ... }`.
///
/// Any function in `meta.functions` whose C signature can't be marshalled
/// directly, and that isn't in `excludes` or `overrides`, fails the build.
pub fn Module(comptime c: type, comptime meta: type, comptime config: anytype) type {
    return struct {
        const module = config.name;
        const Overrides = config.overrides;

        pub const classes: []const ClassDef = blk: {
            var out: [meta.structs.len]ClassDef = undefined;
            for (meta.structs, &out) |s, *d| d.* = .{ .name = s, .T = @field(c, s) };
            const final = out;
            break :blk &final;
        };

        pub const B = Binder(module, classes, config.free);
        const Kind = B.Kind;

        fn canonical(comptime class: []const u8) []const u8 {
            for (meta.aliases) |a| if (std.mem.eql(u8, a.alias, class)) return a.target;
            return class;
        }

        fn findFunction(comptime name: []const u8) bool {
            for (meta.functions) |f| if (std.mem.eql(u8, f.name, name)) return true;
            return false;
        }

        fn isExcluded(comptime name: []const u8) bool {
            for (config.excludes) |e| if (std.mem.eql(u8, e[0], name)) return true;
            return false;
        }

        fn methodKey(comptime class: []const u8, comptime kind: Kind, comptime sig: []const u8) []const u8 {
            return module ++ "." ++ class ++ "." ++ (if (kind == .static) "static " else "") ++ sig;
        }

        const DeclKind = enum { static_fn, method_fn, getter, setter };

        const Decl = struct {
            class: []const u8,
            kind: DeclKind,
            name: []const u8,
            arity: usize,
            param_names: []const []const u8,
            raw_params: ?[]const u8,
            doc: []const u8,
            method: Method,
        };

        // Pre-validate everything in one pass and count total declarations so
        // `decls` is built in a single O(N) fixed-size array (no quadratic `++`).
        const decl_count: usize = blk: {
            @setEvalBranchQuota(200_000);
            var n: usize = 0;
            var problems: []const u8 = "";

            for (meta.functions) |func| {
                const excluded = isExcluded(func.name);
                const overridden = @hasDecl(Overrides, func.name);
                if (excluded and overridden) {
                    problems = problems ++ "\n  " ++ func.name ++ ": listed in both `excludes` and `overrides`";
                    continue;
                }
                if (excluded) continue;
                if (overridden) {
                    const val = @field(Overrides, func.name);
                    if (@TypeOf(val) != Raw) {
                        if (B.unsupported(@TypeOf(val))) |why| {
                            problems = problems ++ "\n  " ++ func.name ++ " (override): " ++ why;
                            continue;
                        }
                    }
                    n += 1;
                    continue;
                }
                if (!@hasDecl(c, func.name)) {
                    problems = problems ++ "\n  " ++ func.name ++ ": not found by translate-c";
                    continue;
                }
                if (B.unsupported(@TypeOf(@field(c, func.name)))) |why| {
                    problems = problems ++ "\n  " ++ func.name ++ ": " ++ why;
                    continue;
                }
                n += 1;
            }

            // Reject stale excludes or overrides for functions no longer in the header.
            for (config.excludes) |e| {
                if (!findFunction(e[0]))
                    problems = problems ++ "\n  " ++ e[0] ++ ": listed in `excludes` but not in the header";
            }
            for (@typeInfo(Overrides).@"struct".decl_names) |dname| {
                if (!findFunction(dname))
                    problems = problems ++ "\n  " ++ dname ++ ": declared in `overrides` but not in the header";
            }

            if (problems.len != 0)
                @compileError(module ++ ": binding errors:" ++ problems);

            n += config.extras.len;

            for (classes) |cls| {
                for (@typeInfo(cls.T).@"struct".field_types) |FT| {
                    if (!B.fieldReadable(FT)) continue;
                    n += 1;
                    if (B.fieldWritable(FT)) n += 1;
                }
            }

            break :blk n;
        };

        const decls: [decl_count]Decl = blk: {
            @setEvalBranchQuota(500_000);
            var out: [decl_count]Decl = undefined;
            var idx: usize = 0;

            for (meta.functions) |func| {
                if (isExcluded(func.name)) continue;
                const wname = wrenName(func.name);
                if (@hasDecl(Overrides, func.name)) {
                    const val = @field(Overrides, func.name);
                    if (@TypeOf(val) == Raw) {
                        const sig = B.signature(wname, val.arity);
                        out[idx] = .{
                            .class = config.class,
                            .kind = .static_fn,
                            .name = wname,
                            .arity = val.arity,
                            .param_names = &.{},
                            .raw_params = val.params,
                            .doc = func.doc,
                            .method = .{ .key = methodKey(config.class, .static, sig), .func = val.func },
                        };
                    } else {
                        const F = @TypeOf(val);
                        const a = B.arity(F, .static);
                        const sig = B.signature(wname, a);
                        out[idx] = .{
                            .class = config.class,
                            .kind = .static_fn,
                            .name = wname,
                            .arity = a,
                            .param_names = if (func.params.len == a) func.params else &.{},
                            .raw_params = null,
                            .doc = func.doc,
                            .method = .{ .key = methodKey(config.class, .static, sig), .func = B.wrap(val, .static, config.class ++ "." ++ sig) },
                        };
                    }
                } else {
                    const f = @field(c, func.name);
                    const F = @TypeOf(f);
                    const a = B.arity(F, .static);
                    const sig = B.signature(wname, a);
                    out[idx] = .{
                        .class = config.class,
                        .kind = .static_fn,
                        .name = wname,
                        .arity = a,
                        .param_names = func.params,
                        .raw_params = null,
                        .doc = func.doc,
                        .method = .{ .key = methodKey(config.class, .static, sig), .func = B.wrap(f, .static, config.class ++ "." ++ sig) },
                    };
                }
                idx += 1;
            }

            for (config.extras) |e| {
                const cls = canonical(e[0]);
                const kind: Kind = e[1];
                const wname = e[2];
                const f = e[3];
                const a = B.arity(@TypeOf(f), kind);
                const sig = B.signature(wname, a);
                out[idx] = .{
                    .class = cls,
                    .kind = if (kind == .static) .static_fn else .method_fn,
                    .name = wname,
                    .arity = a,
                    .param_names = &.{},
                    .raw_params = null,
                    .doc = "",
                    .method = .{ .key = methodKey(cls, kind, sig), .func = B.wrap(f, kind, cls ++ "." ++ sig) },
                };
                idx += 1;
            }

            for (classes) |cls| {
                const s = @typeInfo(cls.T).@"struct";
                for (s.field_names, s.field_types) |fname, FT| {
                    if (!B.fieldReadable(FT)) continue;
                    out[idx] = .{
                        .class = cls.name,
                        .kind = .getter,
                        .name = fname,
                        .arity = 0,
                        .param_names = &.{},
                        .raw_params = null,
                        .doc = "",
                        .method = .{ .key = methodKey(cls.name, .method, fname), .func = B.getter(cls.T, fname) },
                    };
                    idx += 1;
                    if (!B.fieldWritable(FT)) continue;
                    out[idx] = .{
                        .class = cls.name,
                        .kind = .setter,
                        .name = fname,
                        .arity = 1,
                        .param_names = &.{},
                        .raw_params = null,
                        .doc = "",
                        .method = .{ .key = methodKey(cls.name, .method, fname ++ "=(_)"), .func = B.setter(cls.T, fname) },
                    };
                    idx += 1;
                }
            }

            std.debug.assert(idx == decl_count);
            break :blk out;
        };

        pub const methods: []const Method = blk: {
            var out: [decl_count]Method = undefined;
            for (decls, &out) |d, *m| m.* = d.method;
            const final = out;
            break :blk &final;
        };

        pub const foreign_classes: []const Class = blk: {
            var out: [classes.len]Class = undefined;
            for (classes, &out) |cls, *fc| fc.* = .{ .key = module ++ "." ++ cls.name, .allocate = B.allocator(cls.T) };
            const final = out;
            break :blk &final;
        };

        // ---------------------------------------------------------------
        // Runtime Wren source generation
        // ---------------------------------------------------------------

        fn writeParams(w: *std.Io.Writer, d: Decl) !void {
            if (d.raw_params) |rp| {
                try w.writeAll(rp);
                return;
            }
            for (0..d.arity) |i| {
                if (i != 0) try w.writeAll(", ");
                if (i < d.param_names.len and d.param_names[i].len > 0 and d.param_names[i][0] != '_' and !isKeyword(d.param_names[i])) {
                    try w.writeAll(d.param_names[i]);
                } else {
                    try w.writeByte('a' + @as(u8, @intCast(i)));
                }
            }
        }

        fn writeClassDecls(w: *std.Io.Writer, class: []const u8) !void {
            for (decls) |d| {
                if (!std.mem.eql(u8, d.class, class)) continue;
                if (d.doc.len != 0) try w.print("  // {s}\n", .{d.doc});
                switch (d.kind) {
                    .static_fn => {
                        try w.print("  foreign static {s}(", .{d.name});
                        try writeParams(w, d);
                        try w.writeAll(")\n");
                    },
                    .method_fn => {
                        try w.print("  foreign {s}(", .{d.name});
                        try writeParams(w, d);
                        try w.writeAll(")\n");
                    },
                    .getter => try w.print("  foreign {s}\n", .{d.name}),
                    .setter => try w.print("  foreign {s}=(value)\n", .{d.name}),
                }
            }
        }

        fn writeEnumClass(w: *std.Io.Writer, name: []const u8, comptime members: anytype) !void {
            try w.print("\nclass {s} {{\n", .{name});
            inline for (members) |m| {
                if (!@hasDecl(c, m.name)) @compileError("enum constant " ++ m.name ++ " not found by translate-c");
                const val = @field(c, m.name);
                if (m.doc.len == 0) {
                    try w.print("  static {s} {{ {d} }}\n", .{ m.name, val });
                } else {
                    try w.print("  static {s} {{ {d} }} // {s}\n", .{ m.name, val, m.doc });
                }
            }
            try w.writeAll("}\n");
        }

        /// Writes the Wren source of this module to `w`.
        pub fn writeSource(w: *std.Io.Writer) !void {
            comptime @setEvalBranchQuota(100_000);
            try w.print("// Generated by src/bindings/marshal.zig. Run `zig build api` to see it.\n\nclass {s} {{\n", .{config.class});
            try writeClassDecls(w, config.class);
            try w.writeAll("}\n");

            inline for (classes) |cls| {
                try w.print("\nforeign class {s} {{\n", .{cls.name});
                try w.writeAll("  construct new() {}\n");
                const s = @typeInfo(cls.T).@"struct";
                if (comptime B.fullConstructor(cls.T) and s.field_names.len <= 16) {
                    try w.writeAll("  construct new(");
                    inline for (s.field_names, 0..) |fname, i| {
                        if (i != 0) try w.writeAll(", ");
                        try w.writeAll(fname);
                    }
                    try w.writeAll(") {}\n");
                }
                try writeClassDecls(w, cls.name);

                // toString
                try w.print("  toString {{ \"{s}(", .{cls.name});
                comptime var first = true;
                inline for (s.field_names, s.field_types) |fname, FT| {
                    if (comptime B.fieldReadable(FT)) {
                        if (!first) try w.writeAll(", ");
                        try w.print("{s}: %({s})", .{ fname, fname });
                        first = false;
                    }
                }
                try w.writeAll(")\" }\n");

                inline for (config.class_bodies) |b| {
                    if (comptime std.mem.eql(u8, canonical(b[0]), cls.name)) {
                        try w.writeAll(b[1]);
                    }
                }
                try w.writeAll("}\n");
            }

            try w.writeAll("\n");
            for (meta.aliases) |a| {
                try w.print("var {s} = {s}\n", .{ a.alias, a.target });
            }

            inline for (meta.enums) |e| {
                try writeEnumClass(w, e.name, e.members);
                inline for (config.enum_aliases) |a| {
                    if (comptime std.mem.eql(u8, a[1], e.name)) {
                        try writeEnumClass(w, a[0], e.members);
                    }
                }
            }
        }

        /// Allocates the NUL-terminated Wren source for `wren.WrenLoadModuleResult`.
        pub fn allocSource(allocator: std.mem.Allocator) ![:0]u8 {
            var out: std.Io.Writer.Allocating = .init(allocator);
            defer out.deinit();
            try writeSource(&out.writer);
            return try allocator.dupeSentinel(u8, out.written(), 0);
        }
    };
}
