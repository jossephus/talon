//! Generic Wren <-> C marshalling, driven by comptime type reflection.
//!
//! `Module` turns a C header into a Wren module. The functions, structs and
//! enums come from the metadata gen_meta.zig extracts with arocc; their
//! types come from translate-c. A binding file (see `raylib.zig`) only adds
//! what the header can't say: which pointers are arrays, who frees what, and
//! extra methods.
//!
//! `Binder` does the per-call work: reading arguments out of Wren slots, type
//! checking them, calling the function, and turning the result back into a
//! Wren value.
//!
//! Foreign objects carry a type tag in front of the C value. Passing a `Color`
//! where a `Rectangle` is expected raises a Wren runtime error instead of
//! reading the wrong memory.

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

/// How many elements a returned pointer points to.
pub const RetLen = union(enum) {
    /// The value of this parameter (an input count, or an `int *` out-param).
    param: usize,
    fixed: usize,
};

/// Adjustments for C functions whose signature alone is ambiguous.
pub const Spec = struct {
    /// Don't bind this function. The string says why.
    exclude: ?[]const u8 = null,
    /// `{ptr, len}` parameter pairs. The pointer is filled from a Wren List (or
    /// a String for byte buffers) and `len` from its length; `len` is not a
    /// Wren parameter.
    arrays: []const [2]usize = &.{},
    /// `int *` out-parameters. They are not Wren parameters; the value is only
    /// used by `ret_len`.
    out: []const usize = &.{},
    /// The return value is a pointer to this many elements. Byte buffers become
    /// a Wren String, anything else a List.
    ret_len: ?RetLen = null,
    /// A `char *` return is a NUL-terminated string.
    ret_string: bool = false,
    /// The returned pointer was heap-allocated by the library and is freed
    /// (with the module's `free`) once it has been copied into Wren.
    ret_owned: bool = false,
};

/// Wren keywords can't be used as parameter names.
const wren_keywords = [_][]const u8{
    "as",     "break", "class", "construct", "continue", "else", "false", "for",  "foreign", "if",
    "import", "in",    "is",    "null",      "return",   "static", "super", "this", "true",    "var",
    "while",
};

fn isKeyword(comptime s: []const u8) bool {
    for (wren_keywords) |k| if (std.mem.eql(u8, k, s)) return true;
    return false;
}

pub fn z(comptime s: []const u8) [:0]const u8 {
    return std.fmt.comptimePrint("{s}", .{s});
}

/// Joins comptime strings with a single allocation (repeated `++` is quadratic).
pub fn join(comptime parts: []const []const u8) []const u8 {
    comptime {
        var len: usize = 0;
        for (parts) |p| len += p.len;
        @setEvalBranchQuota(len * 4 + 10_000);
        var buf: [len]u8 = undefined;
        var i: usize = 0;
        for (parts) |p| {
            @memcpy(buf[i..][0..p.len], p);
            i += p.len;
        }
        const final = buf;
        return &final;
    }
}

/// "InitWindow" -> "initWindow"
pub fn wrenName(comptime c_name: []const u8) []const u8 {
    return [_]u8{std.ascii.toLower(c_name[0])} ++ c_name[1..];
}

pub fn Binder(
    comptime module: []const u8,
    comptime classes: []const ClassDef,
    /// Frees memory the library handed to us (`Spec.ret_owned`).
    comptime freeFn: fn (?*anyopaque) callconv(.c) void,
) type {
    return struct {
        const Self = @This();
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

        fn isString(comptime T: type) bool {
            return T == [*c]const u8 or T == [*c]u8;
        }

        /// Types that map 1:1 onto a single Wren value.
        pub fn isScalar(comptime T: type) bool {
            return switch (@typeInfo(T)) {
                .bool, .int, .float => true,
                else => isClass(T),
            };
        }

        /// Pointer to a single struct, passed as the foreign object's storage
        /// so the callee can modify it in place (e.g. `ImageResize(Image *)`).
        fn structPtrChild(comptime T: type) ?type {
            const info = @typeInfo(T);
            if (info != .pointer) return null;
            const p = info.pointer;
            if (p.is_const or !(p.size == .c or p.size == .one)) return null;
            return if (isClass(p.child)) p.child else null;
        }

        /// Is `T` usable as a plain (non-array, non-out) argument?
        pub fn argSupported(comptime T: type) bool {
            if (isScalar(T) or T == [*c]const u8) return true;
            if (structPtrChild(T) != null) return true;
            // Zig slices, for hand-written bindings: a Wren List / String.
            const info = @typeInfo(T);
            if (info == .pointer and info.pointer.size == .slice and info.pointer.is_const)
                return isScalar(info.pointer.child);
            return false;
        }

        pub fn retSupported(comptime T: type) bool {
            if (T == void or isScalar(T) or T == [*c]const u8) return true;
            const info = @typeInfo(T);
            if (info == .optional) return retSupported(info.optional.child);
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

        /// Reads a single value. Must not allocate Wren objects (see `getSlice`).
        pub fn get(comptime T: type, vm: ?*wren.WrenVM, slot: c_int, arena: std.mem.Allocator) Error!T {
            if (comptime T == [*c]const u8) {
                return switch (slotType(vm, slot)) {
                    wren.WREN_TYPE_STRING => wren.wrenGetSlotString(vm, slot),
                    wren.WREN_TYPE_NULL => null,
                    else => error.WrongType,
                };
            }
            if (comptime structPtrChild(T)) |C| return try foreignPtr(C, vm, slot);
            if (comptime isClass(T)) return (try foreignPtr(T, vm, slot)).*;

            switch (@typeInfo(T)) {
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
                .pointer => |p| {
                    comptime std.debug.assert(p.size == .slice);
                    return try getSlice(p.child, vm, slot, arena);
                },
                else => @compileError("unsupported Wren argument type " ++ @typeName(T)),
            }
        }

        /// Reads a Wren List (or, for bytes, a String) into a temporary slice.
        /// `null` and empty lists give an empty slice.
        ///
        /// List elements are loaded through slot 0, which the caller has
        /// already consumed (the class for statics, the receiver for methods).
        /// Nothing here allocates a Wren object, so the GC can't run and the
        /// objects in overwritten slots stay alive until the C call returns.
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
                        item.* = try get(E, vm, 0, arena);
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
        /// (zeroed) storage. The class is looked up into `slot` itself, so no
        /// extra slot is needed.
        pub fn newForeign(comptime T: type, vm: ?*wren.WrenVM, slot: c_int) *T {
            wren.wrenGetVariable(vm, module_z, comptime z(className(T)), slot);
            const box: *Boxed(T) = @ptrCast(@alignCast(wren.wrenSetSlotNewForeign(vm, slot, slot, @sizeOf(Boxed(T)))));
            box.* = .{ .tag = comptime tagOf(T), .value = std.mem.zeroes(T) };
            return &box.value;
        }

        pub fn put(comptime T: type, vm: ?*wren.WrenVM, slot: c_int, value: T) void {
            if (comptime isString(T)) {
                if (value == null) wren.wrenSetSlotNull(vm, slot) else wren.wrenSetSlotString(vm, slot, value);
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

        /// Writes `items` to slot 0 as a String (bytes) or a List, building
        /// list elements in slot 1.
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

        const Role = union(enum) {
            /// A Wren argument in this slot.
            value: c_int,
            /// A Wren List/String in this slot, feeding `{ptr, len}`.
            array: struct { slot: c_int, len: usize },
            /// Filled in from an array's length.
            array_len,
            /// An `int *` out-parameter.
            out,
        };

        fn arrayLenOf(comptime spec: Spec, comptime i: usize) ?usize {
            for (spec.arrays) |a| if (a[0] == i) return a[1];
            return null;
        }

        fn isArrayLen(comptime spec: Spec, comptime i: usize) bool {
            for (spec.arrays) |a| if (a[1] == i) return true;
            return false;
        }

        fn isOut(comptime spec: Spec, comptime i: usize) bool {
            for (spec.out) |o| if (o == i) return true;
            return false;
        }

        fn roles(comptime F: type, comptime kind: Kind, comptime spec: Spec) []const Role {
            const params = @typeInfo(F).@"fn".params;
            var out: [params.len]Role = undefined;
            var slot: c_int = if (kind == .method) 0 else 1;
            for (0..params.len) |i| {
                if (isArrayLen(spec, i)) {
                    out[i] = .array_len;
                } else if (isOut(spec, i)) {
                    out[i] = .out;
                } else if (arrayLenOf(spec, i)) |len| {
                    out[i] = .{ .array = .{ .slot = slot, .len = len } };
                    slot += 1;
                } else {
                    out[i] = .{ .value = slot };
                    slot += 1;
                }
            }
            const final = out;
            return &final;
        }

        /// Number of Wren arguments (excluding the receiver).
        pub fn arity(comptime F: type, comptime kind: Kind, comptime spec: Spec) usize {
            var n: usize = 0;
            for (roles(F, kind, spec)) |r| switch (r) {
                .value, .array => n += 1,
                else => {},
            };
            return if (kind == .method) n - 1 else n;
        }

        /// Element type of a C array parameter (`const T *`, `T *`, `const void *`).
        fn ArrayElem(comptime P: type) type {
            const p = @typeInfo(P).pointer;
            return if (p.child == anyopaque) u8 else p.child;
        }

        /// Wren signature, e.g. "drawText(_,_,_,_,_)".
        pub fn signature(comptime name: []const u8, comptime n: usize) []const u8 {
            var s: []const u8 = name ++ "(";
            for (0..n) |i| s = s ++ (if (i == 0) "_" else ",_");
            return s ++ ")";
        }

        /// Checks `f` can be bound as-is; returns a description of the first
        /// unsupported parameter or return type, or null.
        pub fn unsupported(comptime F: type, comptime spec: Spec) ?[]const u8 {
            const info = @typeInfo(F).@"fn";
            if (info.is_var_args) return "varargs";
            for (info.params, roles(F, .static, spec), 0..) |p, r, i| {
                const P = p.type.?;
                switch (r) {
                    .value => if (!argSupported(P))
                        return std.fmt.comptimePrint("param {d}: {s}", .{ i, @typeName(P) }),
                    .array => {
                        if (@typeInfo(P) != .pointer) return std.fmt.comptimePrint("param {d} is not a pointer", .{i});
                        const E = ArrayElem(P);
                        if (!isScalar(E)) return std.fmt.comptimePrint("param {d}: array of {s}", .{ i, @typeName(E) });
                    },
                    .array_len => if (@typeInfo(P) != .int)
                        return std.fmt.comptimePrint("param {d}: array length is {s}", .{ i, @typeName(P) }),
                    .out => if (P != [*c]c_int)
                        return std.fmt.comptimePrint("param {d}: out-param is {s}", .{ i, @typeName(P) }),
                }
            }
            const R = info.return_type.?;
            if (spec.ret_len != null) {
                const ri = @typeInfo(R);
                if (ri != .pointer or !isScalar(ri.pointer.child))
                    return "ret_len set but the return type is " ++ @typeName(R);
            } else if (spec.ret_string) {
                if (!isString(R)) return "ret_string set but the return type is " ++ @typeName(R);
            } else if (!retSupported(R)) {
                return "return type " ++ @typeName(R);
            }
            return null;
        }

        /// Wraps `f` as a Wren foreign method. For `.method`, the first C
        /// parameter is the receiver (`this`).
        pub fn wrap(comptime f: anytype, comptime kind: Kind, comptime what: []const u8, comptime spec: Spec) ForeignMethod {
            const F = @TypeOf(f);
            const info = @typeInfo(F).@"fn";
            const rs = comptime roles(F, kind, spec);
            // Only the call's own slots are used: growing the fiber stack from
            // a foreign method (`wrenEnsureSlots`) can leave the interpreter
            // with a dangling stack pointer.
            const n_slots = arity(F, kind, spec) + 1;
            if (spec.ret_len != null and n_slots < 2)
                @compileError(what ++ ": returning a list needs at least one argument slot");

            return struct {
                fn call(vm: ?*wren.WrenVM) callconv(.c) void {
                    var arena_state = std.heap.ArenaAllocator.init(common.allocator);
                    defer arena_state.deinit();
                    const arena = arena_state.allocator();

                    var args: std.meta.ArgsTuple(F) = undefined;
                    var outs: [info.params.len]c_int = @splat(0);

                    inline for (info.params, rs, 0..) |p, r, i| {
                        const P = p.type.?;
                        switch (r) {
                            .value => |slot| {
                                args[i] = get(P, vm, slot, arena) catch
                                    return abort(vm, comptime argError(what, kind, slot, P));
                            },
                            .array => |a| {
                                const E = ArrayElem(P);
                                const items = getSlice(E, vm, a.slot, arena) catch
                                    return abort(vm, comptime std.fmt.comptimePrint(
                                        "{s}: argument {d} must be a List of {s}",
                                        .{ what, a.slot, typeName(E) },
                                    ));
                                args[i] = if (items.len == 0) null else @ptrCast(@constCast(items.ptr));
                                const L = info.params[a.len].type.?;
                                args[a.len] = std.math.cast(L, items.len) orelse
                                    return abort(vm, comptime what ++ ": list is too long");
                            },
                            .array_len => {},
                            .out => args[i] = &outs[i],
                        }
                    }

                    const result = @call(.auto, f, args);
                    const R = @TypeOf(result);

                    if (comptime spec.ret_len) |len_src| {
                        if (result == null) return wren.wrenSetSlotNull(vm, 0);
                        const len: usize = switch (len_src) {
                            .fixed => |n| n,
                            .param => |pi| if (comptime isOut(spec, pi))
                                @intCast(@max(outs[pi], 0))
                            else
                                @intCast(@max(args[pi], 0)),
                        };
                        const E = @typeInfo(R).pointer.child;
                        putSlice(E, vm, result[0..len]);
                    } else if (comptime spec.ret_string) {
                        put([*c]const u8, vm, 0, result);
                    } else {
                        put(R, vm, 0, result);
                    }

                    if (comptime spec.ret_owned) {
                        if (result != null) freeFn(@ptrCast(result));
                    }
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

        /// Fields with a direct Wren representation get a getter (and, unless
        /// read-only, a setter). Pointer fields are not exposed.
        pub fn fieldReadable(comptime T: type) bool {
            if (isScalar(T)) return true;
            const info = @typeInfo(T);
            return info == .array and info.array.child == u8; // char name[32]
        }

        pub fn fieldWritable(comptime T: type) bool {
            return isScalar(T);
        }

        /// Every field can be set from Wren, so `construct new(<fields>)` exists.
        pub fn fullConstructor(comptime T: type) bool {
            const fields = @typeInfo(T).@"struct".fields;
            if (fields.len == 0) return false;
            for (fields) |f| if (!fieldWritable(f.type)) return false;
            return true;
        }

        /// `construct new()` zeroes the value; `construct new(<every field>)`
        /// (when `fullConstructor`) sets each one. Both share this allocator.
        pub fn allocator(comptime T: type) ForeignMethod {
            const fields = @typeInfo(T).@"struct".fields;
            return struct {
                fn allocate(vm: ?*wren.WrenVM) callconv(.c) void {
                    // Slot 0 holds the class, the constructor arguments follow.
                    const argc = wren.wrenGetSlotCount(vm) - 1;
                    var value = std.mem.zeroes(T);
                    if (comptime fullConstructor(T)) {
                        if (argc == fields.len) {
                            inline for (fields, 1..) |field, slot| {
                                @field(value, field.name) = get(field.type, vm, slot, undefined) catch
                                    return abort(vm, comptime std.fmt.comptimePrint(
                                        "{s}.new: argument {d} ({s}) must be {s}",
                                        .{ className(T), slot, field.name, typeName(field.type) },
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
                    @field(self.*, field) = get(F, vm, 1, undefined) catch
                        return abort(vm, comptime std.fmt.comptimePrint(
                            "{s}.{s}=: value must be {s}",
                            .{ className(T), field, typeName(F) },
                        ));
                    wren.wrenSetSlotNull(vm, 0);
                }
            }.call;
        }

        /// Wren parameter list, using the C names where known.
        pub fn paramList(comptime names: []const []const u8, comptime F: type, comptime kind: Kind, comptime spec: Spec) []const u8 {
            const rs = roles(F, kind, spec);
            var s: []const u8 = "";
            var first = true;
            for (rs, 0..) |r, i| {
                const slot = switch (r) {
                    .value => |v| v,
                    .array => |a| a.slot,
                    else => continue,
                };
                if (kind == .method and slot == 0) continue;
                const name = if (names.len == rs.len and !isKeyword(names[i]) and names[i].len > 0 and names[i][0] != '_')
                    names[i]
                else
                    &[_]u8{'a' + @as(u8, @intCast(i))};
                s = s ++ (if (first) "" else ", ") ++ name;
                first = false;
            }
            return s;
        }
    };
}

// -------------------------------------------------------------------------
// Whole modules
// -------------------------------------------------------------------------

/// A hand-written foreign method, for the rare binding that doesn't fit the
/// generated wrapper. `params` is the Wren parameter list, e.g. "a, b".
pub const Raw = struct {
    func: ForeignMethod,
    params: []const u8,
};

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
/// gen_meta.zig. `config` also holds:
///
///   * `name`, `class`: the Wren module and the class holding the functions,
///   * `free`: frees memory the library hands over (`Spec.ret_owned`),
///   * `specs`: `.{ "CName", value }` pairs, where value is a `Spec`, a Zig
///     function bound in place of the C one, or a `Raw`,
///   * `extras`: `.{ "Class", .static or .method, "wrenName", function }`,
///   * `class_bodies`: `.{ "Class", "extra Wren code" }`,
///   * `enum_aliases`: `.{ "NewName", "EnumName" }` (an enum copied under
///     another name).
///
/// A function whose signature can't be marshalled, and that has no `specs`
/// entry, fails the build with a list of everything that needs a decision.
pub fn Module(comptime c: type, comptime meta: type, comptime config: anytype) type {
    return struct {
        const module = config.name;

        /// Every complete struct in the header, as a foreign class.
        pub const classes: []const ClassDef = blk: {
            var out: [meta.structs.len]ClassDef = undefined;
            for (meta.structs, &out) |s, *d| d.* = .{ .name = s, .T = @field(c, s) };
            const final = out;
            break :blk &final;
        };

        pub const B = Binder(module, classes, config.free);
        const Kind = B.Kind;

        /// Resolves typedef aliases (`Texture2D` -> `Texture`).
        fn canonical(comptime class: []const u8) []const u8 {
            for (meta.aliases) |a| if (std.mem.eql(u8, a.alias, class)) return a.target;
            return class;
        }

        fn findFunction(comptime name: []const u8) bool {
            for (meta.functions) |f| if (std.mem.eql(u8, f.name, name)) return true;
            return false;
        }

        fn specFor(comptime name: []const u8) ?usize {
            for (config.specs, 0..) |s, i| if (std.mem.eql(u8, s[0], name)) return i;
            return null;
        }

        fn docLine(comptime doc: []const u8) []const u8 {
            return if (doc.len == 0) "" else "  // " ++ doc ++ "\n";
        }

        const Decl = struct {
            class: []const u8,
            line: []const u8,
            method: Method,
        };

        fn methodKey(comptime class: []const u8, comptime kind: Kind, comptime sig: []const u8) []const u8 {
            return module ++ "." ++ class ++ "." ++ (if (kind == .static) "static " else "") ++ sig;
        }

        fn bindFn(
            comptime class: []const u8,
            comptime kind: Kind,
            comptime name: []const u8,
            comptime f: anytype,
            comptime spec: Spec,
            comptime names: []const []const u8,
            comptime doc: []const u8,
        ) Decl {
            const F = @TypeOf(f);
            const sig = B.signature(name, B.arity(F, kind, spec));
            const prefix = if (kind == .static) "  foreign static " else "  foreign ";
            return .{
                .class = class,
                .line = docLine(doc) ++ prefix ++ name ++ "(" ++ B.paramList(names, F, kind, spec) ++ ")\n",
                .method = .{ .key = methodKey(class, kind, sig), .func = B.wrap(f, kind, class ++ "." ++ sig, spec) },
            };
        }

        /// A `T *` parameter followed by a count is an array, which must be
        /// declared in `Spec.arrays` (otherwise it would be treated as a
        /// single object).
        fn looksLikeArray(comptime F: type, comptime spec: Spec, comptime names: []const []const u8) ?[]const u8 {
            const params = @typeInfo(F).@"fn".params;
            if (names.len != params.len) return null;
            for (params, 0..) |p, i| {
                const P = p.type.?;
                if (@typeInfo(P) != .pointer or P == [*c]const u8 or i + 1 >= names.len) continue;
                if (std.mem.indexOfScalar(usize, spec.out, i + 1) != null) continue;
                const next = names[i + 1];
                const counted = std.mem.indexOf(u8, next, "ount") != null or std.mem.eql(u8, next, "instances");
                if (!counted) continue;
                for (spec.arrays) |a| {
                    if (a[0] == i) break;
                } else return std.fmt.comptimePrint("param {d} ({s}) is followed by {s}: add it to `arrays`", .{ i, names[i], next });
            }
            return null;
        }

        fn check(comptime problems: []const u8, comptime fname: []const u8, comptime F: type, comptime spec: Spec, comptime names: []const []const u8) []const u8 {
            var p = problems;
            if (B.unsupported(F, spec)) |why| p = p ++ "\n  " ++ fname ++ ": " ++ why;
            if (looksLikeArray(F, spec, names)) |why| p = p ++ "\n  " ++ fname ++ ": " ++ why;
            return p;
        }

        const decls: []const Decl = blk: {
            @setEvalBranchQuota(50_000_000);
            var out: []const Decl = &.{};
            var problems: []const u8 = "";

            for (meta.functions) |func| {
                const wren_name = wrenName(func.name);
                if (specFor(func.name)) |si| {
                    const value = config.specs[si][1];
                    const V = @TypeOf(value);
                    if (V == Spec) {
                        if (value.exclude != null) continue;
                        const f = @field(c, func.name);
                        problems = check(problems, func.name, @TypeOf(f), value, func.params);
                        out = out ++ &[_]Decl{bindFn(config.class, .static, wren_name, f, value, func.params, func.doc)};
                    } else if (V == Raw) {
                        const sig = B.signature(wren_name, std.mem.count(u8, value.params, ",") + 1);
                        out = out ++ &[_]Decl{.{
                            .class = config.class,
                            .line = docLine(func.doc) ++ "  foreign static " ++ wren_name ++ "(" ++ value.params ++ ")\n",
                            .method = .{ .key = methodKey(config.class, .static, sig), .func = value.func },
                        }};
                    } else {
                        // A Zig function bound in place of the C one.
                        out = out ++ &[_]Decl{bindFn(config.class, .static, wren_name, value, .{}, func.params, func.doc)};
                    }
                    continue;
                }

                if (!@hasDecl(c, func.name)) {
                    problems = problems ++ "\n  " ++ func.name ++ ": not found by translate-c";
                    continue;
                }
                const f = @field(c, func.name);
                const before = problems.len;
                problems = check(problems, func.name, @TypeOf(f), .{}, func.params);
                if (problems.len != before) continue;
                out = out ++ &[_]Decl{bindFn(config.class, .static, wren_name, f, .{}, func.params, func.doc)};
            }

            // A spec for a function the header no longer has would silently do nothing.
            for (config.specs) |s| {
                if (!findFunction(s[0]))
                    problems = problems ++ "\n  " ++ s[0] ++ ": listed in `specs` but not in the header";
            }

            if (problems.len != 0)
                @compileError(module ++ ": these functions need an entry in `specs`:" ++ problems);

            for (config.extras) |e| {
                out = out ++ &[_]Decl{bindFn(canonical(e[0]), e[1], e[2], e[3], .{}, &.{}, "")};
            }

            // Field accessors.
            for (classes) |cls| {
                for (@typeInfo(cls.T).@"struct".fields) |field| {
                    if (!B.fieldReadable(field.type)) continue;
                    out = out ++ &[_]Decl{.{
                        .class = cls.name,
                        .line = "  foreign " ++ field.name ++ "\n",
                        .method = .{ .key = methodKey(cls.name, .method, field.name), .func = B.getter(cls.T, field.name) },
                    }};
                    if (!B.fieldWritable(field.type)) continue;
                    out = out ++ &[_]Decl{.{
                        .class = cls.name,
                        .line = "  foreign " ++ field.name ++ "=(value)\n",
                        .method = .{ .key = methodKey(cls.name, .method, field.name ++ "=(_)"), .func = B.setter(cls.T, field.name) },
                    }};
                }
            }

            const final = out;
            break :blk final;
        };

        /// Foreign method bindings.
        pub const methods: []const Method = blk: {
            var out: [decls.len]Method = undefined;
            for (decls, &out) |d, *m| m.* = d.method;
            const final = out;
            break :blk &final;
        };

        /// Foreign class allocators.
        pub const foreign_classes: []const Class = blk: {
            var out: [classes.len]Class = undefined;
            for (classes, &out) |cls, *fc| fc.* = .{ .key = module ++ "." ++ cls.name, .allocate = B.allocator(cls.T) };
            const final = out;
            break :blk &final;
        };

        fn classLines(comptime class: []const u8) []const []const u8 {
            var lines: []const []const u8 = &.{};
            for (decls) |d| {
                if (std.mem.eql(u8, d.class, class)) lines = lines ++ &[_][]const u8{d.line};
            }
            return lines;
        }

        fn classBody(comptime class: []const u8) []const u8 {
            for (config.class_bodies) |b| if (std.mem.eql(u8, canonical(b[0]), class)) return b[1];
            return "";
        }

        fn constructors(comptime T: type) []const u8 {
            const fields = @typeInfo(T).@"struct".fields;
            var s: []const u8 = "  construct new() {}\n";
            if (B.fullConstructor(T) and fields.len <= 16) { // Wren allows 16 parameters
                s = s ++ "  construct new(";
                for (fields, 0..) |f, i| s = s ++ (if (i == 0) "" else ", ") ++ f.name;
                s = s ++ ") {}\n";
            }
            return s;
        }

        fn toStringMethod(comptime name: []const u8, comptime T: type) []const u8 {
            var s: []const u8 = "  toString { \"" ++ name ++ "(";
            var first = true;
            for (@typeInfo(T).@"struct".fields) |f| {
                if (!B.fieldReadable(f.type)) continue;
                s = s ++ (if (first) "" else ", ") ++ f.name ++ ": %(" ++ f.name ++ ")";
                first = false;
            }
            return s ++ ")\" }\n";
        }

        fn enumClass(comptime name: []const u8, comptime members: anytype) []const u8 {
            var s: []const u8 = "\nclass " ++ name ++ " {\n";
            for (members) |m| {
                if (!@hasDecl(c, m.name)) @compileError("enum constant " ++ m.name ++ " not found by translate-c");
                const doc = if (m.doc.len == 0) "" else " // " ++ m.doc;
                s = s ++ std.fmt.comptimePrint("  static {s} {{ {d} }}{s}\n", .{ m.name, @field(c, m.name), doc });
            }
            return s ++ "}\n";
        }

        /// The Wren source of the module.
        pub const source: [:0]const u8 = blk: {
            @setEvalBranchQuota(50_000_000);
            var parts: []const []const u8 = &.{
                "// Generated by src/bindings/marshal.zig. Run `zig build api` to see it.\n\nclass " ++ config.class ++ " {\n",
            };
            parts = parts ++ classLines(config.class) ++ &[_][]const u8{"}\n"};

            for (classes) |cls| {
                parts = parts ++ &[_][]const u8{ "\nforeign class " ++ cls.name ++ " {\n", constructors(cls.T) };
                parts = parts ++ classLines(cls.name);
                parts = parts ++ &[_][]const u8{ toStringMethod(cls.name, cls.T), classBody(cls.name), "}\n" };
            }

            parts = parts ++ &[_][]const u8{"\n"};
            for (meta.aliases) |a| parts = parts ++ &[_][]const u8{"var " ++ a.alias ++ " = " ++ a.target ++ "\n"};

            for (meta.enums) |e| {
                parts = parts ++ &[_][]const u8{enumClass(e.name, e.members)};
                for (config.enum_aliases) |a| {
                    if (std.mem.eql(u8, a[1], e.name)) parts = parts ++ &[_][]const u8{enumClass(a[0], e.members)};
                }
            }

            break :blk z(join(parts));
        };
    };
}
