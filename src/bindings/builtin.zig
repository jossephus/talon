const common = @import("../common.zig");
const wren = common.wren;

/// `Build.shouldStop()`: true once hot reload or the web playground asked the
/// running program to stop (see `runtime.requestStop`).
pub fn shouldStop(vm: ?*wren.WrenVM) callconv(.c) void {
    wren.wrenSetSlotBool(vm, 0, common.stop_requested.load(.acquire));
}
