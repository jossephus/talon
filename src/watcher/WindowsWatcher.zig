const WindowsWatcher = @This();

const std = @import("std");
/// Win32 declarations used by the watcher. Most of these were removed from
/// `std.os.windows` in Zig 0.16, so they are declared here directly.
const windows = struct {
    pub const DWORD = u32;
    pub const BOOL = c_int;
    pub const WCHAR = u16;
    pub const ULONG_PTR = usize;
    pub const HANDLE = *anyopaque;
    pub const LPCSTR = [*:0]const u8;
    pub const MAX_PATH = 260;
    pub const INFINITE: DWORD = 0xFFFFFFFF;
    pub const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(std.math.maxInt(usize));

    pub const GENERIC_READ: DWORD = 0x80000000;
    pub const FILE_SHARE_READ: DWORD = 0x00000001;
    pub const FILE_SHARE_WRITE: DWORD = 0x00000002;
    pub const FILE_SHARE_DELETE: DWORD = 0x00000004;
    pub const OPEN_EXISTING: DWORD = 3;
    pub const FILE_FLAG_BACKUP_SEMANTICS: DWORD = 0x02000000;
    pub const FILE_FLAG_OVERLAPPED: DWORD = 0x40000000;

    pub const FILE_NOTIFY_CHANGE_FILE_NAME: DWORD = 0x00000001;
    pub const FILE_NOTIFY_CHANGE_DIR_NAME: DWORD = 0x00000002;
    pub const FILE_NOTIFY_CHANGE_LAST_WRITE: DWORD = 0x00000010;

    pub const FILE_ACTION_ADDED: DWORD = 1;
    pub const FILE_ACTION_REMOVED: DWORD = 2;
    pub const FILE_ACTION_MODIFIED: DWORD = 3;
    pub const FILE_ACTION_RENAMED_OLD_NAME: DWORD = 4;
    pub const FILE_ACTION_RENAMED_NEW_NAME: DWORD = 5;

    pub const OVERLAPPED = extern struct {
        Internal: ULONG_PTR = 0,
        InternalHigh: ULONG_PTR = 0,
        Offset: DWORD = 0,
        OffsetHigh: DWORD = 0,
        hEvent: ?HANDLE = null,
    };

    pub const SECURITY_ATTRIBUTES = extern struct {
        nLength: DWORD,
        lpSecurityDescriptor: ?*anyopaque,
        bInheritHandle: BOOL,
    };

    pub extern "kernel32" fn CloseHandle(hObject: HANDLE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn GetLastError() callconv(.winapi) DWORD;
    pub extern "kernel32" fn CreateIoCompletionPort(
        FileHandle: HANDLE,
        ExistingCompletionPort: ?HANDLE,
        CompletionKey: ULONG_PTR,
        NumberOfConcurrentThreads: DWORD,
    ) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn GetQueuedCompletionStatus(
        CompletionPort: HANDLE,
        lpNumberOfBytesTransferred: *DWORD,
        lpCompletionKey: *ULONG_PTR,
        lpOverlapped: *?*OVERLAPPED,
        dwMilliseconds: DWORD,
    ) callconv(.winapi) BOOL;
    pub extern "kernel32" fn ReadDirectoryChangesW(
        hDirectory: HANDLE,
        lpBuffer: *anyopaque,
        nBufferLength: DWORD,
        bWatchSubtree: BOOL,
        dwNotifyFilter: DWORD,
        lpBytesReturned: ?*DWORD,
        lpOverlapped: ?*OVERLAPPED,
        lpCompletionRoutine: ?*const anyopaque,
    ) callconv(.winapi) BOOL;
};
const Debouncer = @import("hot.zig").Debouncer;

const log = std.log.scoped(.watcher);

const notify_filter: windows.DWORD = windows.FILE_NOTIFY_CHANGE_FILE_NAME |
    windows.FILE_NOTIFY_CHANGE_DIR_NAME |
    windows.FILE_NOTIFY_CHANGE_LAST_WRITE;

const CompletionKey = usize;
/// Values should be a multiple of `ReadBufferEntrySize`
const ReadBufferIndex = u32;
const ReadBufferEntrySize = 1024;

const WatchEntry = struct {
    dir_path: [:0]const u8,
    dir_handle: windows.HANDLE,

    overlap: windows.OVERLAPPED = .{},
    buf_idx: ReadBufferIndex,
};

debouncer: *Debouncer,
iocp_port: windows.HANDLE,
entries: std.AutoHashMap(CompletionKey, WatchEntry),
read_buffer: []u8,

pub fn init(
    gpa: std.mem.Allocator,
    debouncer: *Debouncer,
    dir_paths: []const []const u8,
) !WindowsWatcher {
    // `errdefer |err|` was removed in Zig 0.17; log at the call site instead.
    return initInner(gpa, debouncer, dir_paths) catch |err| {
        std.log.err("error: unable to start the file watcher: {s}", .{@errorName(err)});
        return err;
    };
}

fn initInner(
    gpa: std.mem.Allocator,
    debouncer: *Debouncer,
    dir_paths: []const []const u8,
) !WindowsWatcher {

    var watcher = WindowsWatcher{
        .debouncer = debouncer,
        .iocp_port = windows.INVALID_HANDLE_VALUE,
        .entries = std.AutoHashMap(CompletionKey, WatchEntry).init(gpa),
        .read_buffer = undefined,
    };
    errdefer {
        var iter = watcher.entries.valueIterator();
        while (iter.next()) |entry| {
            _ = windows.CloseHandle(entry.dir_handle);
            gpa.free(entry.dir_path);
        }
        watcher.entries.deinit();
    }

    // Doubles as the number of WatchEntries
    var comp_key: CompletionKey = 0;

    for (dir_paths) |path| {
        const in_path = try gpa.dupeSentinel(u8, path, 0);
        try watcher.entries.putNoClobber(
            comp_key,
            try addPath(in_path, comp_key, &watcher.iocp_port),
        );
        comp_key += 1;
    }

    watcher.read_buffer = try gpa.alloc(u8, ReadBufferEntrySize * comp_key);

    // Here we need pointers to both the read_buffer and entry overlapped structs,
    // which we can only do after setting up everything else.
    watcher.entries.lockPointers();
    for (0..comp_key) |key| {
        const entry = watcher.entries.getPtr(key).?;
        if (windows.ReadDirectoryChangesW(
            entry.dir_handle,
            @ptrCast(@alignCast(&watcher.read_buffer[entry.buf_idx])),
            ReadBufferEntrySize,
            @intFromBool(true),
            notify_filter,
            null,
            &entry.overlap,
            null,
        ) == 0) {
            log.err("ReadDirectoryChanges error: {d}", .{windows.GetLastError()});
            return error.QueueFailed;
        }
    }
    return watcher;
}

fn addPath(
    path: [:0]const u8,
    /// Assumed to increment by 1 after each invocation, starting at 0.
    key: CompletionKey,
    port: *windows.HANDLE,
) !WatchEntry {
    const dir_handle = CreateFileA(
        path,
        windows.GENERIC_READ, // FILE_LIST_DIRECTORY,
        windows.FILE_SHARE_READ | windows.FILE_SHARE_WRITE | windows.FILE_SHARE_DELETE,
        null,
        windows.OPEN_EXISTING,
        windows.FILE_FLAG_BACKUP_SEMANTICS | windows.FILE_FLAG_OVERLAPPED,
        null,
    );
    if (dir_handle == windows.INVALID_HANDLE_VALUE) {
        log.err(
            "Unable to open directory {s}: {d}",
            .{ path, windows.GetLastError() },
        );
        return error.InvalidHandle;
    }

    const existing: ?windows.HANDLE = if (port.* == windows.INVALID_HANDLE_VALUE) null else port.*;
    const new_port = windows.CreateIoCompletionPort(dir_handle, existing, key, 0) orelse {
        log.err("CreateIoCompletionPort error: {d}", .{windows.GetLastError()});
        return error.CreateIoCompletionPortFailed;
    };
    if (existing == null) port.* = new_port;

    return .{
        .dir_path = path,
        .dir_handle = dir_handle,
        .buf_idx = @intCast(ReadBufferEntrySize * key),
    };
}

pub fn start(watcher: *WindowsWatcher) !void {
    const t = try std.Thread.spawn(.{}, WindowsWatcher.listen, .{watcher});
    t.detach();
}

pub fn listen(watcher: *WindowsWatcher) !void {
    var dont_care: struct {
        bytes_transferred: windows.DWORD = undefined,
        overlap: ?*windows.OVERLAPPED = undefined,
    } = .{};

    var key: CompletionKey = undefined;
    while (true) {
        // Waits here until any of the directory handles associated with the iocp port
        // have been updated.
        if (windows.GetQueuedCompletionStatus(
            watcher.iocp_port,
            &dont_care.bytes_transferred,
            &key,
            &dont_care.overlap,
            windows.INFINITE,
        ) == 0) {
            log.err("GetQueuedCompletionStatus error: {d}", .{windows.GetLastError()});
            return error.WaitFailed;
        }

        const entry = watcher.entries.getPtr(key) orelse @panic("Invalid CompletionKey");

        var info_iter: NotifyInfoIterator = .{
            .buf = watcher.read_buffer[entry.buf_idx..][0..ReadBufferEntrySize],
        };
        var path_buf: [windows.MAX_PATH]u8 = undefined;
        while (info_iter.next()) |info| {
            const filename: []const u8 = blk: {
                const n = try std.unicode.utf16LeToUtf8(
                    &path_buf,
                    @as([*]const u16, @ptrCast(@alignCast(&info.FileName)))[0 .. info.FileNameLength / 2],
                );
                break :blk path_buf[0..n];
            };

            const args = .{ entry.dir_path, filename };
            switch (info.Action) {
                windows.FILE_ACTION_ADDED => log.debug("added  {s}/{s}", args),
                windows.FILE_ACTION_REMOVED => log.debug("removed  {s}/{s}", args),
                windows.FILE_ACTION_MODIFIED => log.debug("modified  {s}/{s}", args),
                windows.FILE_ACTION_RENAMED_OLD_NAME => log.debug("renamed_old_name {s}/{s}", args),
                windows.FILE_ACTION_RENAMED_NEW_NAME => log.debug("renamed_new_name  {s}/{s}", args),
                else => log.debug("Unknown Action {s}/{s}", args),
            }

            watcher.debouncer.newEvent();
        }

        // Re-queue the directory entry
        if (windows.ReadDirectoryChangesW(
            entry.dir_handle,
            @ptrCast(@alignCast(&watcher.read_buffer[entry.buf_idx])),
            ReadBufferEntrySize,
            @intFromBool(true),
            notify_filter,
            null,
            &entry.overlap,
            null,
        ) == 0) {
            log.err("ReadDirectoryChanges error: {d}", .{windows.GetLastError()});
            return error.QueueFailed;
        }
    }
}

/// Walks the FILE_NOTIFY_INFORMATION records written by ReadDirectoryChangesW.
const NotifyInfoIterator = struct {
    buf: []u8,
    index: ?usize = 0,

    fn next(it: *NotifyInfoIterator) ?*align(1) FILE_NOTIFY_INFORMATION {
        const index = it.index orelse return null;
        const info: *align(1) FILE_NOTIFY_INFORMATION = @ptrCast(&it.buf[index]);
        it.index = if (info.NextEntryOffset == 0) null else index + info.NextEntryOffset;
        return info;
    }
};

const FILE_NOTIFY_INFORMATION = extern struct {
    NextEntryOffset: windows.DWORD,
    Action: windows.DWORD,
    FileNameLength: windows.DWORD,
    /// Flexible array member
    FileName: windows.WCHAR,
};

extern "kernel32" fn CreateFileA(
    lpFileName: windows.LPCSTR,
    dwDesiredAccess: windows.DWORD,
    dwShareMode: windows.DWORD,
    lpSecurityAttributes: ?*windows.SECURITY_ATTRIBUTES,
    dwCreationDisposition: windows.DWORD,
    dwFlagsAndAttributes: windows.DWORD,
    hTemplateFile: ?windows.HANDLE,
) callconv(.winapi) windows.HANDLE;
