//! Example demonstrating prefix-matching options.
//! Shows --with-*, --enable-*, --disable-* style flags.

const std = @import("std");
const args = @import("args");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();

    var parser = try args.ArgumentParser.init(allocator, .{
        .name = "prefix-example",
        .description = "Demonstrates prefix-matching options",
        .config = .{ .exit_on_error = false },
    });
    defer parser.deinit();

    try parser.addFlag("verbose", .{ .short = 'v', .help = "Enable verbose output" });

    // Prefix options capture the suffix: --with-<feature> stores "<feature>".
    try parser.addPrefixOption("--with-", .{
        .name = "with",
        .help = "Enable features matching --with-<feature> pattern",
    });

    try parser.addPrefixOption("--enable-", .{
        .name = "enable",
        .help = "Enable components matching --enable-<component> pattern",
    });

    var result = parser.parseProcess(init) catch |err| {
        if (err == args.ParseError.MissingRequired) {
            try parser.printHelp();
            return;
        }
        return err;
    };
    defer result.deinit();

    const verbose = result.getBool("verbose") orelse false;
    if (verbose) {
        std.debug.print("Verbose mode enabled\n", .{});
    }

    if (result.getString("with")) |feature| {
        std.debug.print("With feature activated: {s}\n", .{feature});
    } else if (result.getBool("with") orelse false) {
        std.debug.print("With feature activated\n", .{});
    }
    if (result.getString("enable")) |component| {
        std.debug.print("Enable component activated: {s}\n", .{component});
    } else if (result.getBool("enable") orelse false) {
        std.debug.print("Enable component activated\n", .{});
    }
}
