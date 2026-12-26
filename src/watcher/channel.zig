const std = @import("std");

pub fn Channel(comptime T: type) type {
    return struct {
        io: std.Io,
        lock: std.Io.Mutex = .init,
        buffer: []T,
        head: usize = 0,
        tail: usize = 0,
        count: usize = 0,
        writeable: std.Io.Condition = .init,
        readable: std.Io.Condition = .init,

        const Self = @This();

        pub fn init(io: std.Io, buffer: []T) Self {
            return Self{ .io = io, .buffer = buffer };
        }

        fn isFull(self: *const Self) bool {
            return self.count == self.buffer.len;
        }

        fn isEmpty(self: *const Self) bool {
            return self.count == 0;
        }

        pub fn put(self: *Self, item: T) void {
            self.lock.lockUncancelable(self.io);
            defer {
                self.lock.unlock(self.io);
                self.readable.signal(self.io);
            }

            while (self.isFull()) {
                self.writeable.waitUncancelable(self.io, &self.lock);
            }

            self.buffer[self.tail] = item;
            self.tail = (self.tail + 1) % self.buffer.len;
            self.count += 1;
        }

        pub fn tryPut(self: *Self, item: T) !void {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);

            if (self.isFull()) {
                return error.BufferFull;
            }

            self.buffer[self.tail] = item;
            self.tail = (self.tail + 1) % self.buffer.len;
            self.count += 1;

            self.readable.signal(self.io);
        }

        pub fn get(self: *Self) T {
            self.lock.lockUncancelable(self.io);
            defer {
                self.lock.unlock(self.io);
                self.writeable.signal(self.io);
            }

            while (self.isEmpty()) {
                self.readable.waitUncancelable(self.io, &self.lock);
            }

            const item = self.buffer[self.head];
            self.head = (self.head + 1) % self.buffer.len;
            self.count -= 1;
            return item;
        }

        pub fn getOrNull(self: *Self) ?T {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);

            if (self.isEmpty()) {
                self.writeable.signal(self.io);
                return null;
            }

            const item = self.buffer[self.head];
            self.head = (self.head + 1) % self.buffer.len;
            self.count -= 1;
            return item;
        }
    };
}
