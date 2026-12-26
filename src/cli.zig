//! `talon init`: turns the current folder into a Zig project that builds the
//! game natively or for the web (see `addGame` in talon's build.zig).

const std = @import("std");

const build_zig = @embedFile("templates/game/build.zig.in");
const build_zig_zon = @embedFile("templates/game/build.zig.zon.in");

pub fn init(gpa: std.mem.Allocator, io: std.Io, main_file: []const u8) !void {
    const cwd = std.Io.Dir.cwd();

    for ([_][]const u8{ "build.zig", "build.zig.zon" }) |existing| {
        if (cwd.access(io, existing, .{})) |_| {
            std.debug.print("{s} already exists; not overwriting it.\n", .{existing});
            std.process.exit(1);
        } else |_| {}
    }

    const dir_path = try cwd.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(dir_path);
    const name = try packageName(gpa, std.fs.path.basename(dir_path));
    defer gpa.free(name);
    const fingerprint = try std.fmt.allocPrint(gpa, "0x{x}", .{makeFingerprint(name, dir_path)});
    defer gpa.free(fingerprint);
    const main_path = if (std.mem.startsWith(u8, main_file, "./")) main_file[2..] else main_file;

    const vars = [_][2][]const u8{
        .{ "{{name}}", name },
        .{ "{{main}}", main_path },
        .{ "{{fingerprint}}", fingerprint },
    };
    try writeTemplate(gpa, io, cwd, "build.zig", build_zig, &vars);
    try writeTemplate(gpa, io, cwd, "build.zig.zon", build_zig_zon, &vars);

    std.debug.print(
        \\Created build.zig and build.zig.zon. Add talon as a dependency:
        \\
        \\  zig fetch --save=talon git+https://github.com/jossephus/talon
        \\
        \\Then:
        \\  zig build run                              run the game
        \\  zig build -Dtarget=wasm32-emscripten       web build in zig-out/www
        \\  zig build run -Dtarget=wasm32-emscripten   web build, served locally
        \\
    , .{});
}

fn writeTemplate(
    gpa: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    sub_path: []const u8,
    template: []const u8,
    vars: []const [2][]const u8,
) !void {
    var text = try gpa.dupe(u8, template);
    defer gpa.free(text);
    for (vars) |v| {
        const replaced = try std.mem.replaceOwned(u8, gpa, text, v[0], v[1]);
        gpa.free(text);
        text = replaced;
    }
    const file = try dir.createFile(io, sub_path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, text);
}

/// The package name must be a Zig identifier: "my-game" -> "my_game".
fn packageName(gpa: std.mem.Allocator, dir_name: []const u8) ![]u8 {
    const starts_with_digit = dir_name.len > 0 and std.ascii.isDigit(dir_name[0]);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    if (dir_name.len == 0 or starts_with_digit) try out.appendSlice(gpa, "game_");
    for (dir_name) |c| try out.append(gpa, if (std.ascii.isAlphanumeric(c)) std.ascii.toLower(c) else '_');
    return out.toOwnedSlice(gpa);
}

/// Same layout as Zig's package fingerprint: a random-ish id in the low 32
/// bits and a CRC32 of the package name in the high 32 bits.
fn makeFingerprint(name: []const u8, dir_path: []const u8) u64 {
    var id: u32 = @truncate(std.hash.Wyhash.hash(0, dir_path));
    if (id == 0 or id == std.math.maxInt(u32)) id = 1;
    const checksum: u64 = std.hash.Crc32.hash(name);
    return checksum << 32 | id;
}

test packageName {
    const gpa = std.testing.allocator;
    const cases = [_][2][]const u8{ .{ "my-game", "my_game" }, .{ "Pong", "pong" }, .{ "2048", "game_2048" } };
    for (cases) |c| {
        const got = try packageName(gpa, c[0]);
        defer gpa.free(got);
        try std.testing.expectEqualStrings(c[1], got);
    }
}
