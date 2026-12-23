//! Property and fuzz tests of the public API.
const std = @import("std");
const minish = @import("minish");
const template = @import("template");

fn greetingWrapsName(name: []const u8) !void {
    var buf: [128]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    try template.greet(&writer, name);

    const got = writer.buffered();
    try std.testing.expect(std.mem.startsWith(u8, got, "Hello, "));
    try std.testing.expect(std.mem.endsWith(u8, got, "!\n"));
    try std.testing.expectEqualStrings(name, got["Hello, ".len .. got.len - "!\n".len]);
}

// Property-based test: minish generates names and shrinks failures to a minimal case.
test "greeting wraps any name" {
    const names = minish.gen.string(.{ .max_len = 100, .charset = .printable });
    try minish.check(std.testing.allocator, names, greetingWrapsName, .{});
}

// Fuzz test: `zig build test` replays the corpus, `zig build fuzz` searches for new inputs.
test "greeting fits or fails cleanly" {
    try std.testing.fuzz({}, fuzzGreet, .{
        .corpus = &.{
            // Smith input: u32 length + name bytes, then u64 output capacity (little-endian).
            "\x05\x00\x00\x00world" ++ "\x0e\x00\x00\x00\x00\x00\x00\x00", // exact fit
            "\x05\x00\x00\x00world" ++ "\x0d\x00\x00\x00\x00\x00\x00\x00", // one byte short
        },
    });
}

fn fuzzGreet(_: void, smith: *std.testing.Smith) !void {
    var name_buf: [64]u8 = undefined;
    const name = name_buf[0..smith.slice(&name_buf)];
    var out: [80]u8 = undefined;
    const capacity = smith.valueRangeAtMost(u8, 0, out.len);

    var writer: std.Io.Writer = .fixed(out[0..capacity]);
    const result = template.greet(&writer, name);
    if (capacity < "Hello, !\n".len + name.len) {
        try std.testing.expectError(error.WriteFailed, result);
    } else {
        try result;
        try std.testing.expectEqual("Hello, !\n".len + name.len, writer.buffered().len);
    }
}
