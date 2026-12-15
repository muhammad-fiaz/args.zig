//! Configuration management for args.zig.
//! All warning/conflict messages reuse strings from constants.zig.

const std = @import("std");
const builtin = @import("builtin");
const z = @import("zigantic");
const types = @import("types.zig");
const utils = @import("utils.zig");
const color_mod = @import("color.zig");
const constants = @import("constants.zig");

/// Scalar limits enforced by the internal zigantic schema.
const min_help_line_width = 20;
const max_help_line_width = 1000;
const max_help_indent = 999;
const max_suggestion_distance = 16;

/// Severity of a configuration warning.
pub const ConfigWarningSeverity = enum {
    note,
    warning,
    @"error",
};

/// A single detected configuration issue.
pub const ConfigWarning = struct {
    field: []const u8,
    message: []const u8,
    severity: ConfigWarningSeverity = .warning,
};

/// Global configuration for the argument parser.
/// Global configuration for the argument parser. The model is synthesized from
/// `ConfigSchema`, so fields, types and defaults are declared exactly once.
pub const Config = ConfigSchema.Value;

/// Returns true when every scalar constraint (widths, distances, prefixes)
/// holds. Cross-field combinations are reported by `validate` instead.
pub fn hasValidScalars(cfg: Config) bool {
    // Allocation-free early-exit check: issue paths are built in `scratch`.
    var scratch: [4096]u8 = undefined;
    const issue = z.checkFirst(ConfigScalarSchema, cfg, &scratch, .{}) catch |err| switch (err) {
        // Unusually deep issue paths: fall back to owning validation.
        error.OutOfMemory => {
            var issues = z.validate(ConfigScalarSchema, std.heap.page_allocator, cfg, .{}) catch return false;
            defer issues.deinit();
            return issues.isEmpty();
        },
    };
    return issue == null;
}

/// Validates the config and fills `buf` with detected issues, returning the
/// number written. Message strings are static values from constants.ConfigWarnings.
///
/// Scalar constraints (widths, distances, prefixes) are validated by the
/// internal zigantic schema; cross-field rules are checked natively.
pub fn validate(cfg: Config, buf: []ConfigWarning) usize {
    // 1. Scalar constraints from the internal zigantic schema.
    var count = scalarWarnings(cfg, buf);

    // 2. permissive mode + exit_on_error
    if (cfg.parsing_mode == .permissive and cfg.exit_on_error) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "exit_on_error",
                .message = constants.ConfigWarnings.permissive_exit_on_error,
                .severity = .warning,
            };
            count += 1;
        }
    }

    // 3. ignoring unknown options + exit_on_error
    if (cfg.parsing_mode == .ignore_unknown and cfg.exit_on_error) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "exit_on_error",
                .message = constants.ConfigWarnings.ignore_unknown_exit_on_error,
                .severity = .warning,
            };
            count += 1;
        }
    }

    // 4. use_colors + silent_errors
    if (cfg.use_colors and cfg.silent_errors) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "use_colors",
                .message = constants.ConfigWarnings.colors_silent_errors,
                .severity = .note,
            };
            count += 1;
        }
    }

    // 5. suggest_closest + suggestion_max_distance = 0
    if (cfg.suggest_closest and cfg.suggestion_max_distance == 0) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "suggestion_max_distance",
                .message = constants.ConfigWarnings.suggest_zero_distance,
                .severity = .warning,
            };
            count += 1;
        }
    }

    // 6. allow_negated_flags = false + strict mode
    if (!cfg.allow_negated_flags and cfg.parsing_mode == .strict) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "allow_negated_flags",
                .message = constants.ConfigWarnings.negated_flags_strict,
                .severity = .note,
            };
            count += 1;
        }
    }

    // 7. no suggestion candidates at all
    if (cfg.suggest_closest and !cfg.suggest_builtin_commands and !cfg.suggest_subcommands) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "suggest_builtin_commands",
                .message = constants.ConfigWarnings.no_suggestion_candidates,
                .severity = .note,
            };
            count += 1;
        }
    }

    // 8. help_indent >= help_line_width
    if (cfg.help_indent >= cfg.help_line_width) {
        if (count < buf.len) {
            buf[count] = .{
                .field = "help_indent",
                .message = constants.ConfigWarnings.indent_exceeds_width,
                .severity = .warning,
            };
            count += 1;
        }
    }

    return count;
}

/// Auto-resolves conflicts in a config and returns the clean copy.
/// Conflicts are fixed by choosing the safer/more consistent value.
pub fn autoResolve(input: Config) Config {
    var cfg = input;

    // Scalar constraints validated by the internal schema.
    cfg.help_line_width = std.math.clamp(
        cfg.help_line_width,
        min_help_line_width,
        max_help_line_width,
    );
    cfg.help_indent = @min(cfg.help_indent, max_help_indent);
    cfg.suggestion_max_distance = @min(cfg.suggestion_max_distance, max_suggestion_distance);
    if (cfg.error_prefix.len == 0) cfg.error_prefix = constants.Defaults.error_prefix;
    if (cfg.warning_prefix.len == 0) cfg.warning_prefix = constants.Defaults.warning_prefix;

    // permissive + exit_on_error -> disable exit_on_error
    if (cfg.parsing_mode == .permissive and cfg.exit_on_error) {
        cfg.exit_on_error = false;
    }

    // ignore_unknown + exit_on_error -> disable exit_on_error
    if (cfg.parsing_mode == .ignore_unknown and cfg.exit_on_error) {
        cfg.exit_on_error = false;
    }

    // suggest_closest + distance=0 -> set distance to default
    if (cfg.suggest_closest and cfg.suggestion_max_distance == 0) {
        cfg.suggestion_max_distance = 3;
    }

    // use_colors + silent_errors -> disable colors (useless with silent)
    if (cfg.use_colors and cfg.silent_errors) {
        cfg.use_colors = false;
    }

    // help_indent >= help_line_width -> clamp indent
    if (cfg.help_indent >= cfg.help_line_width) {
        cfg.help_indent = cfg.help_line_width / 3;
    }

    return cfg;
}

/// Internal schema for `utils.ColorTheme`, used by `Config.colors`.
const ColorThemeSchema = z.enumType(utils.ColorTheme, .{});

/// Zigantic object schema for `Config`. This is the single definition of the
/// configuration model: field names, types and defaults all live here, and
/// `Config` is its `Value`. Nullable fields default to null.
const ConfigSchema = ConfigFull: {
    // zigantic resolves object fields quadratically; cover the full struct.
    @setEvalBranchQuota(20000);
    break :ConfigFull z.objectOf(.{
        .use_colors = z.withDefault(z.boolean(.{}), true),
        .colors = z.withDefault(z.optional(ColorThemeSchema), null),
        .help_line_width = z.withDefault(z.integer(usize, .{ .min = min_help_line_width, .max = max_help_line_width }), 80),
        .help_indent = z.withDefault(z.integer(usize, .{ .min = 0, .max = max_help_indent }), 24),
        .show_defaults = z.withDefault(z.boolean(.{}), true),
        .show_env_vars = z.withDefault(z.boolean(.{}), true),
        .program_name = z.withDefault(z.optional(z.string(.{})), null),
        .exit_on_error = z.withDefault(z.boolean(.{}), true),
        .parsing_mode = z.withDefault(z.enumType(types.ParsingMode, .{}), .strict),
        .allow_short_clusters = z.withDefault(z.boolean(.{}), true),
        .allow_inline_values = z.withDefault(z.boolean(.{}), true),
        .allow_brackets = z.withDefault(z.boolean(.{}), true),
        .allow_interspersed = z.withDefault(z.boolean(.{}), true),
        .allow_negated_flags = z.withDefault(z.boolean(.{}), true),
        .case_sensitive = z.withDefault(z.boolean(.{}), true),
        .env_prefix = z.withDefault(z.optional(z.string(.{})), null),
        .silent_errors = z.withDefault(z.boolean(.{}), false),
        .suggest_closest = z.withDefault(z.boolean(.{}), true),
        .suggestion_max_distance = z.withDefault(z.integer(usize, .{ .min = 0, .max = max_suggestion_distance }), 3),
        .suggest_builtin_commands = z.withDefault(z.boolean(.{}), true),
        .suggest_subcommands = z.withDefault(z.boolean(.{}), true),
        .error_prefix = z.withDefault(z.string(.{ .min = 1 }), constants.Defaults.error_prefix),
        .warning_prefix = z.withDefault(z.string(.{ .min = 1 }), constants.Defaults.warning_prefix),
        .unknown_option_hint = z.withDefault(z.optional(z.string(.{})), null),
        .unknown_subcommand_hint = z.withDefault(z.optional(z.string(.{})), null),
        .unknown_option_message = z.withDefault(z.optional(z.string(.{})), null),
        .unknown_subcommand_message = z.withDefault(z.optional(z.string(.{})), null),
        .app_name = z.withDefault(z.optional(z.string(.{})), null),
        .app_version = z.withDefault(z.optional(z.string(.{})), null),
        .app_description = z.withDefault(z.optional(z.string(.{})), null),
        .app_epilog = z.withDefault(z.optional(z.string(.{})), null),
        .app_author = z.withDefault(z.optional(z.string(.{})), null),
    }, .{ .partial = true });
};

/// Subset of `ConfigSchema` covering the fields that can actually be invalid.
/// It reuses the exact same field schemas, so no constraint is restated, and it
/// keeps `ArgumentParser.init` cheap: only these fields need checking at runtime.
const ConfigScalarSchema = z.object(Config, .{
    .help_line_width = ConfigSchema.fields.help_line_width,
    .help_indent = ConfigSchema.fields.help_indent,
    .suggestion_max_distance = ConfigSchema.fields.suggestion_max_distance,
    .error_prefix = ConfigSchema.fields.error_prefix,
    .warning_prefix = ConfigSchema.fields.warning_prefix,
}, .{ .partial = true });

/// Maps a zigantic issue path to a static field name. The returned slice is a
/// string literal, so it stays valid after the issue list is released.
fn staticFieldName(path: []const u8) []const u8 {
    const name = if (std.mem.startsWith(u8, path, "$.")) path[2..] else path;
    const known = [_][]const u8{
        "help_line_width",
        "help_indent",
        "suggestion_max_distance",
        "error_prefix",
        "warning_prefix",
    };
    for (known) |candidate| {
        if (std.mem.eql(u8, name, candidate)) return candidate;
    }
    return "config";
}

/// Maps a static field name to a static warning message.
fn staticMessage(field: []const u8) []const u8 {
    if (std.mem.eql(u8, field, "help_line_width")) return constants.ConfigWarnings.help_line_width_range;
    if (std.mem.eql(u8, field, "help_indent")) return constants.ConfigWarnings.help_indent_range;
    if (std.mem.eql(u8, field, "suggestion_max_distance")) return constants.ConfigWarnings.suggestion_distance_range;
    if (std.mem.eql(u8, field, "error_prefix") or std.mem.eql(u8, field, "warning_prefix")) return constants.ConfigWarnings.empty_prefix;
    return constants.ErrorMessages.schema_invalid_config;
}

/// Collects scalar configuration violations into `buf` without heap allocation
/// and returns the number written. Reported strings are static.
fn scalarWarnings(self: Config, buf: []ConfigWarning) usize {
    if (buf.len == 0) return 0;

    // Validate on a stack-backed allocator so the common path stays
    // allocation-free; fall back only for unusually large schemas.
    var scratch: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&scratch);
    var issues = z.validate(ConfigSchema, fba.allocator(), self, .{}) catch |err| switch (err) {
        error.OutOfMemory => return scalarWarningsHeap(self, buf),
    };
    defer issues.deinit();
    return collectScalarWarnings(&issues, buf);
}

fn scalarWarningsHeap(self: Config, buf: []ConfigWarning) usize {
    var issues = z.validate(ConfigSchema, std.heap.page_allocator, self, .{}) catch return 0;
    defer issues.deinit();
    return collectScalarWarnings(&issues, buf);
}

fn collectScalarWarnings(issues: *const z.IssueList, buf: []ConfigWarning) usize {
    var count: usize = 0;
    for (0..issues.count()) |index| {
        const field = staticFieldName(issues.at(index).path);
        var duplicate = false;
        for (buf[0..count]) |existing| {
            if (std.mem.eql(u8, existing.field, field)) {
                duplicate = true;
                break;
            }
        }
        if (duplicate) continue;

        buf[count] = .{
            .field = field,
            .message = staticMessage(field),
            .severity = .warning,
        };
        count += 1;
        if (count == buf.len) break;
    }
    return count;
}

const config_io: std.Io = if (builtin.is_test) std.testing.io else std.Io.failing;

var global_config: Config = .{};
var config_mutex = std.Io.Mutex.init;

/// Set the global config directly.
pub fn initConfig(cfg: Config) void {
    config_mutex.lockUncancelable(config_io);
    defer config_mutex.unlock(config_io);
    global_config = cfg;
}

/// Set the global config, automatically resolving any detected conflicts.
/// Prints warnings to stderr before applying (unless silent_errors is set).
pub fn initConfigAutoResolve(cfg: Config) void {
    var warn_buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &warn_buf);

    const resolved = autoResolve(cfg);

    // Print warnings before applying (respects silent_errors on the *original* cfg)
    if (!cfg.silent_errors) {
        const theme = color_mod.resolve(cfg.use_colors, cfg.colors);
        for (warn_buf[0..n]) |w| {
            const prefix = switch (w.severity) {
                .note => constants.Defaults.note_prefix,
                .warning => constants.Defaults.warning_prefix,
                .@"error" => constants.Defaults.error_prefix,
            };
            const style = switch (w.severity) {
                .note => theme.accent,
                .warning => theme.warning,
                .@"error" => theme.error_color,
            };
            if (cfg.use_colors) {
                std.debug.print("{s}{s}{s}: {s}\n", .{ style.slice(), prefix, theme.reset, w.message });
            } else {
                std.debug.print("{s}: {s}\n", .{ prefix, w.message });
            }
        }
    }

    config_mutex.lockUncancelable(config_io);
    defer config_mutex.unlock(config_io);
    global_config = resolved;
}

/// Get the current global config.
pub fn getConfig() Config {
    config_mutex.lockUncancelable(config_io);
    defer config_mutex.unlock(config_io);
    return global_config;
}

/// Reset the global config to defaults.
pub fn resetConfig() void {
    config_mutex.lockUncancelable(config_io);
    defer config_mutex.unlock(config_io);
    global_config = .{};
}

/// Set a single config field by name.
pub fn setConfigValue(comptime field: []const u8, value: anytype) void {
    config_mutex.lockUncancelable(config_io);
    defer config_mutex.unlock(config_io);
    @field(global_config, field) = value;
}

/// Validate the current global config and return the number of warnings found.
/// Fills `buf` with up to `buf.len` warnings.
pub fn validateConfig(buf: []ConfigWarning) usize {
    const cfg = getConfig();
    return validate(cfg, buf);
}

// Tests

test "Config defaults" {
    const cfg: Config = .{};
    try std.testing.expect(cfg.use_colors);
    try std.testing.expect(cfg.exit_on_error);
}

test "Config.validate detects permissive+exit_on_error" {
    const cfg: Config = .{
        .parsing_mode = .permissive,
        .exit_on_error = true,
    };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expect(n >= 1);
    try std.testing.expectEqualStrings("exit_on_error", buf[0].field);
}

test "Config.validate detects suggestion_max_distance=0" {
    const cfg: Config = .{
        .suggest_closest = true,
        .suggestion_max_distance = 0,
    };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expect(n >= 1);
    var found = false;
    for (buf[0..n]) |w| {
        if (std.mem.eql(u8, w.field, "suggestion_max_distance")) found = true;
    }
    try std.testing.expect(found);
}

test "Config.validate detects colors+silent" {
    const cfg: Config = .{
        .use_colors = true,
        .silent_errors = true,
    };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expect(n >= 1);
}

test "Config.validate detects indent >= width" {
    const cfg: Config = .{
        .help_indent = 80,
        .help_line_width = 80,
    };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expect(n >= 1);
}

test "Config.hasValidScalars accepts the default configuration" {
    try std.testing.expect(hasValidScalars(.{}));
}

test "Config.validate reports help_line_width below the minimum" {
    const cfg: Config = .{ .help_line_width = 5, .help_indent = 0 };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqualStrings("help_line_width", buf[0].field);
    try std.testing.expect(!hasValidScalars(cfg));
}

test "Config.validate reports empty prefixes" {
    const cfg: Config = .{ .error_prefix = "" };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expect(n >= 1);
    try std.testing.expectEqualStrings("error_prefix", buf[0].field);
}

test "Config.validate reports multiple scalar violations" {
    const cfg: Config = .{
        .help_line_width = 2,
        .help_indent = 0,
        .suggestion_max_distance = 99,
    };
    var buf: [16]ConfigWarning = undefined;
    const n = validate(cfg, &buf);
    try std.testing.expectEqual(@as(usize, 2), n);
}

test "Config.autoResolve clamps scalar values" {
    const cfg: Config = .{
        .help_line_width = 5,
        .help_indent = 5000,
        .suggestion_max_distance = 99,
        .error_prefix = "",
    };
    const resolved = autoResolve(cfg);
    try std.testing.expectEqual(@as(usize, min_help_line_width), resolved.help_line_width);
    try std.testing.expectEqual(@as(usize, min_help_line_width / 3), resolved.help_indent);
    try std.testing.expectEqual(@as(usize, max_suggestion_distance), resolved.suggestion_max_distance);
    try std.testing.expectEqualStrings(constants.Defaults.error_prefix, resolved.error_prefix);
    try std.testing.expect(hasValidScalars(resolved));
}

test "Config.autoResolve fixes permissive+exit_on_error" {
    const cfg: Config = .{
        .parsing_mode = .permissive,
        .exit_on_error = true,
    };
    const resolved = autoResolve(cfg);
    try std.testing.expect(!resolved.exit_on_error);
}

test "Config.autoResolve fixes distance=0" {
    const cfg: Config = .{
        .suggest_closest = true,
        .suggestion_max_distance = 0,
    };
    const resolved = autoResolve(cfg);
    try std.testing.expect(resolved.suggestion_max_distance > 0);
}

test "initConfig and getConfig" {
    initConfig(.{ .use_colors = false });
    defer resetConfig();

    const cfg = getConfig();
    try std.testing.expect(!cfg.use_colors);
}

test "setConfigValue" {
    resetConfig();
    defer resetConfig();

    setConfigValue("use_colors", false);
    const cfg = getConfig();
    try std.testing.expect(!cfg.use_colors);
}

test "validateConfig helper" {
    initConfig(.{ .parsing_mode = .permissive, .exit_on_error = true });
    defer resetConfig();

    var buf: [16]ConfigWarning = undefined;
    const n = validateConfig(&buf);
    try std.testing.expect(n >= 1);
}
