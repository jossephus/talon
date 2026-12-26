const MacosWatcher = @This();

const std = @import("std");
const Debouncer = @import("hot.zig").Debouncer;

/// The small subset of CoreFoundation / FSEvents used here, declared by hand
/// (`@cImport` was removed in Zig 0.17 and translating the CoreServices umbrella
/// header is far more than we need).
const c = struct {
    pub const CFIndex = c_long;
    pub const CFStringRef = ?*const anyopaque;
    pub const CFArrayRef = ?*const anyopaque;
    pub const CFAllocatorRef = ?*const anyopaque;
    pub const CFRunLoopRef = ?*anyopaque;
    pub const CFStringEncoding = u32;
    pub const CFTimeInterval = f64;
    pub const FSEventStreamRef = ?*anyopaque;
    pub const ConstFSEventStreamRef = ?*const anyopaque;
    pub const FSEventStreamEventFlags = u32;
    pub const FSEventStreamEventId = u64;
    pub const FSEventStreamCreateFlags = u32;

    pub const kCFStringEncodingUTF8: CFStringEncoding = 0x08000100;
    pub const kFSEventStreamEventIdSinceNow: FSEventStreamEventId = 0xFFFFFFFFFFFFFFFF;
    pub const kFSEventStreamCreateFlagFileEvents: FSEventStreamCreateFlags = 0x00000010;

    pub const FSEventStreamContext = extern struct {
        version: CFIndex = 0,
        info: ?*anyopaque = null,
        retain: ?*const fn (?*const anyopaque) callconv(.c) ?*const anyopaque = null,
        release: ?*const fn (?*const anyopaque) callconv(.c) void = null,
        copyDescription: ?*const fn (?*const anyopaque) callconv(.c) CFStringRef = null,
    };

    pub const FSEventStreamCallback = *const fn (
        ConstFSEventStreamRef,
        ?*anyopaque,
        usize,
        ?*anyopaque,
        ?[*]const FSEventStreamEventFlags,
        ?[*]const FSEventStreamEventId,
    ) callconv(.c) void;

    pub extern "c" const kCFRunLoopDefaultMode: CFStringRef;

    pub extern "c" fn CFStringCreateWithCString(alloc: CFAllocatorRef, cStr: [*]const u8, encoding: CFStringEncoding) CFStringRef;
    pub extern "c" fn CFArrayCreate(allocator: CFAllocatorRef, values: ?[*]const ?*const anyopaque, numValues: CFIndex, callBacks: ?*const anyopaque) CFArrayRef;
    pub extern "c" fn CFRelease(cf: ?*const anyopaque) void;
    pub extern "c" fn CFRunLoopGetCurrent() CFRunLoopRef;
    pub extern "c" fn CFRunLoopRun() void;
    pub extern "c" fn FSEventStreamCreate(
        allocator: CFAllocatorRef,
        callback: FSEventStreamCallback,
        context: ?*FSEventStreamContext,
        pathsToWatch: CFArrayRef,
        sinceWhen: FSEventStreamEventId,
        latency: CFTimeInterval,
        flags: FSEventStreamCreateFlags,
    ) FSEventStreamRef;
    pub extern "c" fn FSEventStreamScheduleWithRunLoop(streamRef: FSEventStreamRef, runLoop: CFRunLoopRef, runLoopMode: CFStringRef) void;
    pub extern "c" fn FSEventStreamStart(streamRef: FSEventStreamRef) u8;
    pub extern "c" fn FSEventStreamStop(streamRef: FSEventStreamRef) void;
    pub extern "c" fn FSEventStreamInvalidate(streamRef: FSEventStreamRef) void;
    pub extern "c" fn FSEventStreamRelease(streamRef: FSEventStreamRef) void;
};

const log = std.log.scoped(.watcher);

gpa: std.mem.Allocator,
debouncer: *Debouncer,
dir_paths: []const []const u8,

pub fn init(
    gpa: std.mem.Allocator,
    debouncer: *Debouncer,
    dir_paths: []const []const u8,
) !MacosWatcher {
    return .{
        .gpa = gpa,
        .debouncer = debouncer,
        .dir_paths = dir_paths,
    };
}

pub fn start(watcher: *MacosWatcher) !void {
    const t = try std.Thread.spawn(.{}, MacosWatcher.listen, .{watcher});
    t.detach();
}

pub fn listen(watcher: *MacosWatcher) void {
    // `errdefer |err|` was removed in Zig 0.17; handle the error at the call site.
    watcher.listenInner() catch |err| switch (err) {
        error.OutOfMemory => {
            std.log.err("Out of memory", .{});
            std.process.exit(1);
        },
    };
}

fn listenInner(watcher: *MacosWatcher) error{OutOfMemory}!void {
    const macos_paths = try watcher.gpa.alloc(
        c.CFStringRef,
        watcher.dir_paths.len,
    );
    defer watcher.gpa.free(macos_paths);

    for (watcher.dir_paths, macos_paths) |str, *ref| {
        ref.* = c.CFStringCreateWithCString(
            null,
            str.ptr,
            c.kCFStringEncodingUTF8,
        );
    }

    const paths_to_watch: c.CFArrayRef = c.CFArrayCreate(
        null,
        @ptrCast(macos_paths.ptr),
        @intCast(macos_paths.len),
        null,
    );

    var stream_context: c.FSEventStreamContext = .{ .info = watcher };
    const stream: c.FSEventStreamRef = c.FSEventStreamCreate(
        null,
        &macosCallback,
        &stream_context,
        paths_to_watch,
        c.kFSEventStreamEventIdSinceNow,
        0.05,
        c.kFSEventStreamCreateFlagFileEvents,
    );

    c.FSEventStreamScheduleWithRunLoop(
        stream,
        c.CFRunLoopGetCurrent(),
        c.kCFRunLoopDefaultMode,
    );

    if (c.FSEventStreamStart(stream) == 0) {
        std.log.err("error: macos watcher FSEventStreamStart failed", .{});
    }

    c.CFRunLoopRun();

    c.FSEventStreamStop(stream);
    c.FSEventStreamInvalidate(stream);
    c.FSEventStreamRelease(stream);

    c.CFRelease(paths_to_watch);
}

pub fn macosCallback(
    streamRef: c.ConstFSEventStreamRef,
    clientCallBackInfo: ?*anyopaque,
    numEvents: usize,
    eventPaths: ?*anyopaque,
    eventFlags: ?[*]const c.FSEventStreamEventFlags,
    eventIds: ?[*]const c.FSEventStreamEventId,
) callconv(.c) void {
    _ = eventIds;
    _ = eventFlags;
    _ = streamRef;
    const watcher: *MacosWatcher = @alignCast(@ptrCast(clientCallBackInfo));

    const paths: [*][*:0]u8 = @alignCast(@ptrCast(eventPaths));
    for (paths[0..numEvents]) |p| {
        const path = std.mem.span(p);
        log.debug("Changed: {s}\n", .{path});

        // const basename = std.fs.path.basename(path);
        // var base_path = path[0 .. path.len - basename.len];
        // if (std.mem.endsWith(u8, base_path, "/"))
        //     base_path = base_path[0 .. base_path.len - 1];
        watcher.debouncer.newEvent();
    }
}
