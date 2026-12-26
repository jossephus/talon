const std = @import("std");
const common = @import("common.zig");
const runtime = @import("runtime.zig");
const hot = @import("watcher/hot.zig");
const cli = @import("cli.zig");

const usage =
    \\usage:
    \\  talon <main.wren>          run a game
    \\  talon --hot <main.wren>    run it and restart it when a file changes
    \\  talon init [main.wren]     set up build.zig for native and web builds
    \\
;

const Command = enum {
    @"--hot",
    init,
    // Old names for `init`, from when native and web builds needed separate setups.
    @"init-exe",
    @"init-wasm",
};

pub fn main(init: std.process.Init) !void {
    common.io_instance = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    if (args.len < 2) return fail(usage, .{});

    const command = std.meta.stringToEnum(Command, args[1]) orelse {
        if (args.len > 2) return fail("unknown command: {s}\n" ++ usage, .{args[1]});
        const result = try runtime.runFile(args[1]);
        if (result != .success) std.process.exit(1);
        return;
    };

    switch (command) {
        .@"--hot" => {
            if (args.len < 3) return fail(usage, .{});
            try hot.hot(common.allocator, init.io, args[2]);
        },
        .init, .@"init-exe", .@"init-wasm" => {
            const main_file = if (args.len > 2) args[2] else "main.wren";
            try cli.init(common.allocator, init.io, main_file);
        },
    }
}

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print(fmt, args);
    std.process.exit(2);
}
