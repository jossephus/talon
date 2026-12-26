//! Comptime parser for raylib-style C headers.
//!
//! translate-c gives us exact parameter and return *types*, but not parameter
//! names, the list of functions that belong to the public API, or which
//! constants belong to which enum. Those come from the header text itself:
//!
//!   RLAPI void InitWindow(int width, int height, const char *title);
//!   typedef enum { KEY_NULL = 0, KEY_APOSTROPHE = 39, ... } KeyboardKey;
//!
//! Only names are read here. Values and types always come from translate-c, so
//! a parse mistake shows up as a compile error, never as a wrong binding.

const std = @import("std");

pub const Function = struct {
    name: []const u8,
    /// Parameter names, in order. Empty for `(void)`.
    params: []const []const u8,
    varargs: bool,
};

pub const Enum = struct {
    name: []const u8,
    members: []const []const u8,
};

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Every `<prefix> ... Name(params);` declaration, in header order.
pub fn functions(comptime src: []const u8, comptime prefix: []const u8) []const Function {
    comptime {
        @setEvalBranchQuota(20_000_000);
        var out: []const Function = &.{};
        var lines = std.mem.splitScalar(u8, src, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (!std.mem.startsWith(u8, line, prefix)) continue;

            const open = std.mem.indexOfScalar(u8, line, '(') orelse continue;
            const close = std.mem.indexOfScalarPos(u8, line, open, ')') orelse continue;

            var start = open;
            while (start > 0 and isIdent(line[start - 1])) start -= 1;
            const name = line[start..open];

            var params: []const []const u8 = &.{};
            var varargs = false;
            const inner = std.mem.trim(u8, line[open + 1 .. close], " \t");
            if (inner.len != 0 and !std.mem.eql(u8, inner, "void")) {
                var it = std.mem.splitScalar(u8, inner, ',');
                while (it.next()) |p_raw| {
                    const p = std.mem.trim(u8, p_raw, " \t");
                    if (std.mem.eql(u8, p, "...")) {
                        varargs = true;
                        continue;
                    }
                    // The parameter name is the last identifier: `const char *title`.
                    var end = p.len;
                    while (end > 0 and !isIdent(p[end - 1])) end -= 1; // e.g. `name[]`
                    var s = end;
                    while (s > 0 and isIdent(p[s - 1])) s -= 1;
                    params = params ++ &[_][]const u8{p[s..end]};
                }
            }

            out = out ++ &[_]Function{.{ .name = name, .params = params, .varargs = varargs }};
        }
        const result = out;
        return result;
    }
}

/// Every `typedef enum { A = 1, B, ... } Name;` block, in header order.
pub fn enums(comptime src: []const u8) []const Enum {
    comptime {
        @setEvalBranchQuota(20_000_000);
        var out: []const Enum = &.{};
        var lines = std.mem.splitScalar(u8, src, '\n');
        var members: []const []const u8 = &.{};
        var inside = false;
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (!inside) {
                if (std.mem.startsWith(u8, line, "typedef enum")) {
                    inside = true;
                    members = &.{};
                }
                continue;
            }
            if (std.mem.startsWith(u8, line, "}")) {
                const name = std.mem.trim(u8, line[1..], " \t;");
                out = out ++ &[_]Enum{.{ .name = name, .members = members }};
                inside = false;
                continue;
            }
            if (line.len == 0 or !std.ascii.isUpper(line[0])) continue;
            var end: usize = 0;
            while (end < line.len and isIdent(line[end])) end += 1;
            members = members ++ &[_][]const u8{line[0..end]};
        }
        const result = out;
        return result;
    }
}

pub fn find(comptime list: []const Function, comptime name: []const u8) ?Function {
    for (list) |f| {
        if (std.mem.eql(u8, f.name, name)) return f;
    }
    return null;
}
