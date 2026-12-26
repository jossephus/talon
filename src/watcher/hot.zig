const std = @import("std");
const ws = @import("websocket.zig");
const Channel = @import("channel.zig").Channel;
const builtin = @import("builtin");
const Watcher = switch (builtin.target.os.tag) {
    .linux => @import("LinuxWatcher.zig"),
    .macos => @import("MacosWatcher.zig"),
    .windows => @import("WindowsWatcher.zig"),
    else => @compileError("unsupported platform"),
};
const runProgramHot = @import("../main.zig").runProgramHot;
pub var stop_signal = std.atomic.Value(bool).init(false);
var program_thread: ?std.Thread = null;

pub const ServeEvent = union(enum) {
    change,
    connect: ws.Connection,
    disconnect: ws.Connection,
};

const RunContext = struct {
    gpa: std.mem.Allocator,
    path: []const u8,
};

pub const VmContext = struct {
    stop_signal: *std.atomic.Value(bool),
};

fn runProgramThreadFn(context: RunContext) !void {
    // It's now the responsibility of `runProgram` to accept this
    // stop_signal and check it periodically inside its own loops.
    try runProgramHot(context.path, &stop_signal);
}

fn startProgramThread(gpa: std.mem.Allocator, path: []const u8) !void {
    // Ensure the signal is false before starting.
    stop_signal.store(false, .release);

    const context = RunContext{
        .gpa = gpa,
        .path = path,
    };

    // Spawn the new thread!
    program_thread = try std.Thread.spawn(.{}, runProgramThreadFn, .{context});
    std.log.info("Program thread started.", .{});
}

pub fn hot(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    std.log.info("hot {s}", .{path});

    var buf: [64]ServeEvent = undefined;
    var channel: Channel(ServeEvent) = .init(io, &buf);

    var debouncer: Debouncer = .{
        .io = io,
        .cascade_window_ms = 25,
        .channel = &channel,
    };
    debouncer.start() catch |err| {
        std.log.err(
            "error: unable to start debouncer: {s}",
            .{@errorName(err)},
        );
        return;
    };

    var dirs_to_watch: std.ArrayListUnmanaged([:0]const u8) = .empty;
    defer if (builtin.mode == .debug) dirs_to_watch.deinit(gpa);

    try dirs_to_watch.append(gpa, try gpa.dupeSentinel(u8, ".", 0));

    var dir = try std.Io.Dir.cwd().openDir(io, ".", .{ .iterate = true });
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind == .directory) {
            // entry.name is the relative path for the subdirectory
            try dirs_to_watch.append(gpa, try gpa.dupeSentinel(u8, entry.name, 0));
        }
    }

    var watcher: Watcher = try .init(
        gpa,
        &debouncer,
        dirs_to_watch.items,
    );

    watcher.start() catch |err| {
        std.log.err(
            "error: unable to start file watcher: {s}",
            .{@errorName(err)},
        );
        return;
    };

    var build_lock: std.Io.RwLock = .init;

    //    try runProgram(path);

    try startProgramThread(gpa, path);

    var websockets: std.array_hash_map.Auto(
        std.Io.net.Socket.Handle,
        ws.Connection,
    ) = .empty;

    while (true) {
        const event = channel.get();
        std.log.debug("new event: {s}", .{@tagName(event)});
        switch (event) {
            .change => {
                build_lock.lockUncancelable(io);
                // try runProgram(path);

                stop_signal.store(true, .release);

                if (program_thread) |thread| {
                    thread.join();
                    program_thread = null;
                }

                stop_signal.store(true, .release);

                try startProgramThread(gpa, path);

                build_lock.unlock(io);

                for (websockets.entries.items(.value)) |*conn| {
                    conn.writeMessage(
                        \\{ "command": "reload_all" }
                    , .text) catch |err| {
                        std.log.debug(
                            "error writing to ws: {s}",
                            .{@errorName(err)},
                        );
                    };
                }
            },
            .connect => |conn| {
                try websockets.put(gpa, conn.stream.socket.handle, conn);
            },
            .disconnect => |conn| {
                // the server thread will take care of closing the connection
                // as the corresponding thread shuts down
                _ = websockets.swapRemove(conn.stream.socket.handle);
            },
        }
    }

    // Debug print to check
    for (dirs_to_watch.items) |p| {
        std.debug.print("Watching: {s}\n", .{p});
    }
}

pub const Debouncer = struct {
    io: std.Io,
    cascade_window_ms: i64,

    cascade_mutex: std.Io.Mutex = .init,
    cascade_condition: std.Io.Condition = .init,
    cascade_start_ms: i64 = 0,
    channel: *Channel(ServeEvent),

    /// Thread-safe. To be called when a new event comes in
    pub fn newEvent(d: *Debouncer) void {
        {
            d.cascade_mutex.lockUncancelable(d.io);
            defer d.cascade_mutex.unlock(d.io);
            d.cascade_start_ms = d.nowMs();
        }
        d.cascade_condition.signal(d.io);
    }

    fn nowMs(d: *Debouncer) i64 {
        return std.Io.Timestamp.now(d.io, .awake).toMilliseconds();
    }

    pub fn start(d: *Debouncer) !void {
        const t = try std.Thread.spawn(.{}, Debouncer.notify, .{d});
        t.detach();
    }

    pub fn notify(d: *Debouncer) void {
        while (true) {
            d.cascade_mutex.lockUncancelable(d.io);
            defer d.cascade_mutex.unlock(d.io);

            while (d.cascade_start_ms == 0) {
                // no active cascade
                d.cascade_condition.waitUncancelable(d.io, &d.cascade_mutex);
            }
            // cascade != 0
            while (true) {
                const time_passed = d.nowMs() - d.cascade_start_ms;
                if (time_passed >= d.cascade_window_ms) break;
                d.cascade_mutex.unlock(d.io);
                const sleep_ms = d.cascade_window_ms - time_passed;
                d.io.sleep(.fromMilliseconds(sleep_ms), .awake) catch {};
                d.cascade_mutex.lockUncancelable(d.io);
            }

            // We have slept enough, "commit" the cascade window and
            // trigger a new build.
            d.cascade_start_ms = 0;
            d.channel.put(.change);
        }
    }
};
