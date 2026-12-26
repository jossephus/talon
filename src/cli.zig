const std = @import("std");

pub fn initWasm(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    const dockerFile = @embedFile("templates/wasm/Dockerfile");
    const dockerComposeFile = @embedFile("templates/wasm/docker-compose.yml");
    const shellHtmlFile = @embedFile("templates/wasm/shell.html");

    const cwd = std.Io.Dir.cwd();
    const dir_name = try cwd.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(dir_name);
    const project_name = std.fs.path.basename(dir_name);

    const dockerfile_content = try gpa.dupe(u8, dockerFile);
    defer gpa.free(dockerfile_content);

    const dockerfile_replaced = try std.mem.replaceOwned(
        u8,
        gpa,
        dockerfile_content,
        "{{{ PROJECT_NAME }}}",
        project_name,
    );
    defer gpa.free(dockerfile_replaced);

    const dockerfile_final = try std.mem.replaceOwned(
        u8,
        gpa,
        dockerfile_replaced,
        "{{{ MAIN_FILE }}}",
        path,
    );
    defer gpa.free(dockerfile_final);

    const compose_content = try gpa.dupe(u8, dockerComposeFile);
    defer gpa.free(compose_content);

    const compose_replaced = try std.mem.replaceOwned(
        u8,
        gpa,
        compose_content,
        "{{{ PROJECT_NAME }}}",
        project_name,
    );
    defer gpa.free(compose_replaced);

    try writeFile(io, cwd, "Dockerfile", dockerfile_final);

    try writeFile(io, cwd, "docker-compose.yml", compose_replaced);

    try writeFile(io, cwd, "shell.html", shellHtmlFile);
}

pub fn initExe(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    const dockerFile = @embedFile("templates/exe/Dockerfile");
    const dockerComposeFile = @embedFile("templates/exe/docker-compose.yml");

    const cwd = std.Io.Dir.cwd();
    const dir_name = try cwd.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(dir_name);
    const project_name = std.fs.path.basename(dir_name);

    const dockerfile_content = try gpa.dupe(u8, dockerFile);
    defer gpa.free(dockerfile_content);

    const dockerfile_replaced = try std.mem.replaceOwned(
        u8,
        gpa,
        dockerfile_content,
        "{{{ PROJECT_NAME }}}",
        project_name,
    );
    defer gpa.free(dockerfile_replaced);

    const dockerfile_final = try std.mem.replaceOwned(
        u8,
        gpa,
        dockerfile_replaced,
        "{{{ MAIN_FILE }}}",
        path,
    );
    defer gpa.free(dockerfile_final);

    const compose_content = try gpa.dupe(u8, dockerComposeFile);
    defer gpa.free(compose_content);

    const compose_replaced = try std.mem.replaceOwned(
        u8,
        gpa,
        compose_content,
        "{{{ PROJECT_NAME }}}",
        project_name,
    );
    defer gpa.free(compose_replaced);

    try writeFile(io, cwd, "Dockerfile", dockerfile_final);

    try writeFile(io, cwd, "docker-compose.yml", compose_replaced);
}

fn writeFile(io: std.Io, dir: std.Io.Dir, sub_path: []const u8, contents: []const u8) !void {
    const file = try dir.createFile(io, sub_path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
}
