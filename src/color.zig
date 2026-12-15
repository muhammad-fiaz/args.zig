//! Internal color engine backed by tint.zig.
//!
//! tint is an implementation detail: this module is not re-exported from
//! args.zig, and no tint type appears in the public API. `Theme` owns its SGR
//! sequences, so slices returned by `Sequence.slice()` stay valid for as long
//! as the theme value does.

const std = @import("std");
const tint = @import("tint");
const utils = @import("utils.zig");

pub const ColorTheme = utils.ColorTheme;

/// Resolved SGR sequences for one color theme.
pub const Theme = struct {
    reset: []const u8,
    bold: tint.ansi.Sequence,
    dim: tint.ansi.Sequence,
    header: tint.ansi.Sequence,
    section: tint.ansi.Sequence,
    option: tint.ansi.Sequence,
    argument: tint.ansi.Sequence,
    meta: tint.ansi.Sequence,
    warning: tint.ansi.Sequence,
    error_color: tint.ansi.Sequence,
    accent: tint.ansi.Sequence,

    /// A theme that emits no escape sequences at all.
    pub fn none() Theme {
        return .{
            .reset = "",
            .bold = .{},
            .dim = .{},
            .header = .{},
            .section = .{},
            .option = .{},
            .argument = .{},
            .meta = .{},
            .warning = .{},
            .error_color = .{},
            .accent = .{},
        };
    }
};

/// Resolves the theme for a config, disabling colors when requested or when
/// the theme is explicitly `.none`.
pub fn resolve(use_colors: bool, theme: ?ColorTheme) Theme {
    if (!use_colors) return Theme.none();

    const colors = tint.color.ansi4;
    const styles = tint.style;
    const bold = styles.bold.toAnsi();
    const dim = styles.dim.toAnsi();

    return switch (theme orelse .standard) {
        .none => Theme.none(),
        .standard => .{
            .reset = tint.ansi.reset.all,
            .bold = bold,
            .dim = dim,
            .header = colors.yellow.fg(),
            .section = colors.yellow.fg(),
            .option = colors.green.fg(),
            .argument = colors.cyan.fg(),
            .meta = dim,
            .warning = colors.yellow.fg(),
            .error_color = colors.red.fg(),
            .accent = colors.cyan.fg(),
        },
        .bright => .{
            .reset = tint.ansi.reset.all,
            .bold = bold,
            .dim = dim,
            .header = colors.brightYellow.fg(),
            .section = colors.brightYellow.fg(),
            .option = colors.brightGreen.fg(),
            .argument = colors.brightCyan.fg(),
            .meta = dim,
            .warning = colors.brightYellow.fg(),
            .error_color = colors.brightRed.fg(),
            .accent = colors.brightCyan.fg(),
        },
    };
}

test "resolve returns styled sequences" {
    const theme = resolve(true, null);
    try std.testing.expectEqualStrings("\x1b[33m", theme.header.slice());
    try std.testing.expectEqualStrings("\x1b[0m", theme.reset);
}

test "resolve honors use_colors and the none theme" {
    try std.testing.expectEqual(@as(usize, 0), resolve(false, null).header.slice().len);
    try std.testing.expectEqual(@as(usize, 0), resolve(true, .none).option.slice().len);
    try std.testing.expectEqualStrings("", resolve(false, null).reset);
}

test "bright theme differs from standard" {
    const standard = resolve(true, .standard);
    const bright = resolve(true, .bright);
    try std.testing.expect(!std.mem.eql(u8, standard.option.slice(), bright.option.slice()));
}
