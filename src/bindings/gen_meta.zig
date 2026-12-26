//! Build-time tool: reads Clang's `-Xclang -ast-dump=json` output for a C
//! header and writes a Zig file with the metadata the bindings need that
//! translate-c doesn't keep:
//!
//!   * the functions declared in the header itself (not in its includes),
//!     with their parameter names,
//!   * each enum (named by its typedef) and its members,
//!   * each complete struct (named by its typedef) and the other typedefs
//!     naming it (`typedef Texture Texture2D;`),
//!   * the `// comment` at the end of each declaration's line, as docs.
//!
//! Types and values still come from translate-c; this only provides names.
//!
//! Usage: gen_meta <ast.json> <header.h> <out.zig>

const std = @import("std");

const EnumMember = struct {
    name: []const u8,
    offset: ?u32,
};

const RecordInfo = struct {
    /// Struct tag name, or "" for an anonymous `typedef struct { ... } Foo;`.
    tag_name: []const u8,
    /// Canonical typedef name once assigned (for anonymous structs).
    canonical: ?[]const u8 = null,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) {
        std.debug.print("usage: {s} <ast.json> <header.h> <out.zig>\n", .{args[0]});
        return error.Usage;
    }
    const ast_path, const header_path, const out_path = .{ args[1], args[2], args[3] };

    const cwd = std.Io.Dir.cwd();
    const ast_bytes = try cwd.readFileAlloc(io, ast_path, arena, .limited(64 * 1024 * 1024));
    const header_buf = try cwd.readFileAlloc(io, header_path, arena, .limited(16 * 1024 * 1024));

    const parsed = try std.json.parseFromSlice(std.json.Value, arena, ast_bytes, .{});
    const root_obj = switch (parsed.value) {
        .object => |o| o,
        else => return error.InvalidAst,
    };
    const decls = getArray(root_obj, "inner") orelse return error.InvalidAst;

    const header_base = std.fs.path.basename(header_path);

    var complete_records = std.StringHashMap(RecordInfo).init(arena);
    var enum_decls = std.StringHashMap([]const EnumMember).init(arena);

    const FuncEntry = struct {
        name: []const u8,
        params: []const []const u8,
        varargs: bool,
        offset: ?u32,
    };
    const EnumEntry = struct {
        name: []const u8,
        members: []const EnumMember,
    };

    var functions: std.ArrayList(FuncEntry) = .empty;
    var enums: std.ArrayList(EnumEntry) = .empty;
    var structs: std.ArrayList([]const u8) = .empty;
    var aliases: std.ArrayList([2][]const u8) = .empty;

    // Clang omits `loc.file` when a declaration is in the same file as the
    // previous one, so we track the active file as we walk top-level decls.
    var cur_file: ?[]const u8 = null;

    for (decls) |decl_val| {
        const decl = switch (decl_val) {
            .object => |o| o,
            else => continue,
        };
        if (declFile(decl)) |f| cur_file = f;
        if (!matchesHeader(cur_file, header_path, header_base)) continue;

        const kind = getString(decl, "kind") orelse continue;

        if (std.mem.eql(u8, kind, "RecordDecl")) {
            if (!getBool(decl, "completeDefinition")) continue;
            const tag = getString(decl, "tagUsed") orelse continue;
            if (!std.mem.eql(u8, tag, "struct")) continue;
            const id = getString(decl, "id") orelse continue;
            const tag_name = getString(decl, "name") orelse "";
            try complete_records.put(id, .{ .tag_name = tag_name });
        } else if (std.mem.eql(u8, kind, "EnumDecl")) {
            const id = getString(decl, "id") orelse continue;
            const inner = getArray(decl, "inner") orelse continue;
            var members: std.ArrayList(EnumMember) = .empty;
            for (inner) |item| {
                const obj = switch (item) {
                    .object => |o| o,
                    else => continue,
                };
                if (!std.mem.eql(u8, getString(obj, "kind") orelse "", "EnumConstantDecl")) continue;
                const name = getString(obj, "name") orelse continue;
                try members.append(arena, .{ .name = name, .offset = declOffset(obj) });
            }
            if (members.items.len > 0) {
                try enum_decls.put(id, members.items);
            }
        } else if (std.mem.eql(u8, kind, "TypedefDecl")) {
            const name = getString(decl, "name") orelse continue;
            const inner = getArray(decl, "inner") orelse continue;
            if (inner.len == 0) continue;
            const target_type = switch (inner[0]) {
                .object => |o| o,
                else => continue,
            };
            const type_kind = getString(target_type, "kind") orelse continue;

            if (std.mem.eql(u8, type_kind, "EnumType")) {
                const eid = referencedDeclId(target_type) orelse continue;
                if (enum_decls.get(eid)) |members| {
                    try enums.append(arena, .{ .name = name, .members = members });
                }
            } else if (unwrapRecordType(target_type)) |rec_type| {
                const rid = referencedDeclId(rec_type) orelse continue;
                const info = complete_records.getPtr(rid) orelse continue;
                if (info.canonical) |canon| {
                    if (!std.mem.eql(u8, name, canon)) {
                        try aliases.append(arena, .{ name, canon });
                    }
                } else if (info.tag_name.len == 0 or std.mem.eql(u8, name, info.tag_name)) {
                    info.canonical = name;
                    try structs.append(arena, name);
                } else {
                    try aliases.append(arena, .{ name, info.tag_name });
                }
            }
        } else if (std.mem.eql(u8, kind, "FunctionDecl")) {
            if (std.mem.eql(u8, getString(decl, "storageClass") orelse "", "static")) continue;
            const name = getString(decl, "name") orelse continue;

            var params: std.ArrayList([]const u8) = .empty;
            var has_body = false;
            if (getArray(decl, "inner")) |inner| {
                for (inner) |item| {
                    const obj = switch (item) {
                        .object => |o| o,
                        else => continue,
                    };
                    const item_kind = getString(obj, "kind") orelse continue;
                    if (std.mem.eql(u8, item_kind, "CompoundStmt")) {
                        has_body = true;
                        break;
                    }
                    if (std.mem.eql(u8, item_kind, "ParmVarDecl")) {
                        try params.append(arena, getString(obj, "name") orelse "");
                    }
                }
            }
            if (has_body) continue;

            try functions.append(arena, .{
                .name = name,
                .params = params.items,
                .varargs = getBool(decl, "variadic"),
                .offset = declOffset(decl),
            });
        }
    }

    // A header that parses to nothing (wrong file, broken include) should not
    // silently produce empty bindings.
    if (functions.items.len == 0) return error.NoFunctions;

    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll(
        \\// Generated by src/bindings/gen_meta.zig from Clang AST JSON. Do not edit.
        \\
        \\pub const Function = struct {
        \\    name: []const u8,
        \\    params: []const []const u8,
        \\    varargs: bool,
        \\    doc: []const u8,
        \\};
        \\
        \\pub const Member = struct {
        \\    name: []const u8,
        \\    doc: []const u8,
        \\};
        \\
        \\pub const Enum = struct {
        \\    name: []const u8,
        \\    members: []const Member,
        \\};
        \\
        \\/// `alias` is another typedef name for struct `target`.
        \\pub const Alias = struct {
        \\    alias: []const u8,
        \\    target: []const u8,
        \\};
        \\
        \\
    );

    try w.writeAll("pub const functions = [_]Function{\n");
    for (functions.items) |f| {
        try w.writeAll("    .{ .name = ");
        try writeString(w, f.name);
        try w.writeAll(", .params = &.{");
        for (f.params, 0..) |p, i| {
            if (i != 0) try w.writeAll(", ");
            try writeString(w, p);
        }
        try w.print("}}, .varargs = {}, .doc = ", .{f.varargs});
        try writeString(w, if (f.offset) |off| trailingComment(header_buf, off) else "");
        try w.writeAll(" },\n");
    }
    try w.writeAll("};\n\npub const enums = [_]Enum{\n");

    for (enums.items) |e| {
        try w.writeAll("    .{ .name = ");
        try writeString(w, e.name);
        try w.writeAll(", .members = &.{\n");
        for (e.members) |m| {
            try w.writeAll("        .{ .name = ");
            try writeString(w, m.name);
            try w.writeAll(", .doc = ");
            try writeString(w, if (m.offset) |off| trailingComment(header_buf, off) else "");
            try w.writeAll(" },\n");
        }
        try w.writeAll("    } },\n");
    }
    try w.writeAll("};\n\npub const structs = [_][]const u8{\n");

    for (structs.items) |s| {
        try w.writeAll("    ");
        try writeString(w, s);
        try w.writeAll(",\n");
    }
    try w.writeAll("};\n\npub const aliases = [_]Alias{\n");

    for (aliases.items) |a| {
        try w.writeAll("    .{ .alias = ");
        try writeString(w, a[0]);
        try w.writeAll(", .target = ");
        try writeString(w, a[1]);
        try w.writeAll(" },\n");
    }
    try w.writeAll("};\n");

    try cwd.writeFile(io, .{ .sub_path = out_path, .data = out.written() });
}

fn getObject(obj: std.json.ObjectMap, key: []const u8) ?std.json.ObjectMap {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .object => |o| o,
        else => null,
    };
}

fn getArray(obj: std.json.ObjectMap, key: []const u8) ?[]const std.json.Value {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .array => |a| a.items,
        else => null,
    };
}

fn getString(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn getBool(obj: std.json.ObjectMap, key: []const u8) bool {
    const v = obj.get(key) orelse return false;
    return switch (v) {
        .bool => |b| b,
        else => false,
    };
}

fn getU32(obj: std.json.ObjectMap, key: []const u8) ?u32 {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .integer => |n| if (n >= 0 and n <= std.math.maxInt(u32)) @intCast(n) else null,
        else => null,
    };
}

fn declFile(decl: std.json.ObjectMap) ?[]const u8 {
    const loc = getObject(decl, "loc") orelse return null;
    if (getString(loc, "file")) |f| return f;
    if (getObject(loc, "expansionLoc")) |exp| {
        if (getString(exp, "file")) |f| return f;
    }
    return null;
}

fn declOffset(decl: std.json.ObjectMap) ?u32 {
    const loc = getObject(decl, "loc") orelse return null;
    if (getU32(loc, "offset")) |off| return off;
    if (getObject(loc, "expansionLoc")) |exp| {
        if (getU32(exp, "offset")) |off| return off;
    }
    return null;
}

fn matchesHeader(file: ?[]const u8, header_path: []const u8, header_base: []const u8) bool {
    const f = file orelse return false;
    if (std.mem.eql(u8, f, header_path)) return true;
    return std.mem.eql(u8, std.fs.path.basename(f), header_base);
}

fn referencedDeclId(type_obj: std.json.ObjectMap) ?[]const u8 {
    const decl = getObject(type_obj, "decl") orelse return null;
    return getString(decl, "id");
}

/// Unwraps `TypedefType` / `ElaboratedType` layers to find an underlying `RecordType`.
fn unwrapRecordType(type_obj: std.json.ObjectMap) ?std.json.ObjectMap {
    var cur = type_obj;
    for (0..16) |_| {
        const kind = getString(cur, "kind") orelse return null;
        if (std.mem.eql(u8, kind, "RecordType")) return cur;
        if (std.mem.eql(u8, kind, "TypedefType") or std.mem.eql(u8, kind, "ElaboratedType")) {
            const inner = getArray(cur, "inner") orelse return null;
            if (inner.len == 0) return null;
            cur = switch (inner[0]) {
                .object => |o| o,
                else => return null,
            };
        } else {
            return null;
        }
    }
    return null;
}

/// The text of a `// comment` after `offset` on the same line, or "".
fn trailingComment(buf: []const u8, offset: u32) []const u8 {
    if (offset >= buf.len) return "";
    const eol = std.mem.indexOfScalarPos(u8, buf, offset, '\n') orelse buf.len;
    const line = buf[offset..eol];
    const start = std.mem.indexOf(u8, line, "//") orelse return "";
    return std.mem.trim(u8, line[start + 2 ..], " \t\r");
}

fn writeString(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        0...9, 11...0x1f, 0x7f => try w.print("\\x{x:0>2}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}
