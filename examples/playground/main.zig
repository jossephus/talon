//! The web playground's runtime: runs the code from the editor.

const std = @import("std");
const talon = @import("talon");

/// Called from index.html with the editor's contents.
export fn run(code: [*:0]const u8) void {
    _ = talon.runSource("main", std.mem.span(code), null) catch |err| {
        std.log.err("{s}", .{@errorName(err)});
    };
}

/// The Stop button: the running game's `Raylib.windowShouldClose()` returns
/// true, its loop ends, and `run` returns.
export fn stop_game() void {
    talon.requestStop();
}

pub fn main() void {}
