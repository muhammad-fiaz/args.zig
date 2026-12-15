//! Argument schema definitions for args.zig.
//! Minimum Zig version: 0.17.0

const std = @import("std");
const z = @import("zigantic");
const types = @import("types.zig");
const validation = @import("validation.zig");
const utils = @import("utils.zig");

pub const ValueType = types.ValueType;
pub const ArgAction = types.ArgAction;
pub const DecodeMode = types.DecodeMode;
pub const Nargs = types.Nargs;
pub const ParsedValue = types.ParsedValue;

/// Specifies a conditional requirement: `arg` is required when `when_arg` is
/// present (optionally only when `when_arg` has a specific `when_value`).
pub const RequiredIf = struct {
    /// The argument that triggers this requirement.
    when_arg: []const u8,
    /// If non-null, the requirement only applies when `when_arg` has this value.
    when_value: ?[]const u8 = null,
};

/// Derives argument specifications from a struct type at compile time.
/// Uses Zig 0.17's `lang.Type.Struct` representation (`field_names`,
/// `field_types`, `field_attrs`).
pub fn deriveOptions(comptime T: type) []const ArgSpec {
    if (@typeInfo(T) != .@"struct") @compileError("deriveOptions requires a struct type, found " ++ @typeName(T));

    const info = @typeInfo(T).@"struct";
    const field_count = info.field_names.len;

    comptime var specs: [field_count]ArgSpec = undefined;

    comptime var i: usize = 0;
    inline while (i < field_count) : (i += 1) {
        const field_name: []const u8 = info.field_names[i];
        const FieldType: type = info.field_types[i];

        const kebab_name = comptime blk: {
            var buf: [field_name.len]u8 = undefined;
            for (field_name, 0..) |c, j| {
                buf[j] = if (c == '_') '-' else c;
            }
            const final_buf = buf;
            break :blk final_buf;
        };
        const name_slice: []const u8 = &kebab_name;

        // Duplicate name check.
        inline for (0..i) |prev_idx| {
            if (std.mem.eql(u8, specs[prev_idx].name, name_slice)) {
                @compileError("Duplicate argument name derived from struct: " ++ name_slice);
            }
        }

        const InnerType = if (@typeInfo(FieldType) == .optional) @typeInfo(FieldType).optional.child else FieldType;
        const is_enum = @typeInfo(InnerType) == .@"enum";

        const value_type: ValueType = if (FieldType == bool or FieldType == ?bool)
            .bool
        else if (FieldType == []const u8 or FieldType == ?[]const u8)
            .string
        else if (FieldType == i32 or FieldType == ?i32 or FieldType == i64 or FieldType == ?i64)
            .int
        else if (FieldType == u32 or FieldType == ?u32 or FieldType == u64 or FieldType == ?u64 or FieldType == usize or FieldType == ?usize)
            .uint
        else if (FieldType == f32 or FieldType == ?f32 or FieldType == f64 or FieldType == ?f64)
            .float
        else if (is_enum)
            .choice
        else
            .string;

        const action: ArgAction = if (value_type == .bool) .store_true else .store;
        const is_optional = @typeInfo(FieldType) == .optional;

        // Detect if the struct field has a default value.
        const has_default = info.field_attrs[i].default_value_ptr != null;

        // For non-optional fields that have a struct-level default, convert
        // the default to a string so the parser applies it automatically.
        const default_str: ?[]const u8 = if (!has_default or is_optional) null else blk: {
            const typed_val: FieldType = info.field_attrs[i].defaultValue(FieldType) orelse unreachable;

            break :blk switch (FieldType) {
                []const u8 => typed_val,
                bool => if (typed_val) "true" else "false",
                i32 => std.fmt.comptimePrint("{d}", .{typed_val}),
                i64 => std.fmt.comptimePrint("{d}", .{typed_val}),
                u32 => std.fmt.comptimePrint("{d}", .{typed_val}),
                u64 => std.fmt.comptimePrint("{d}", .{typed_val}),
                usize => std.fmt.comptimePrint("{d}", .{typed_val}),
                f32 => std.fmt.comptimePrint("{d}", .{typed_val}),
                f64 => std.fmt.comptimePrint("{d}", .{typed_val}),
                else => if (@typeInfo(FieldType) == .@"enum")
                    @tagName(typed_val)
                else
                    null,
            };
        };

        specs[i] = .{
            .name = name_slice,
            .long = name_slice,
            .value_type = value_type,
            .action = action,
            .required = !is_optional and action != .store_true and !has_default,
            .default = default_str,
        };
    }

    const final_specs = specs;
    return &final_specs;
}

/// Callback function type.
/// Triggered when the argument is encountered.
/// - name: The argument name or destination.
/// - value: The provided value, or null if it's a flag.
pub const CallbackFn = *const fn (name: []const u8, value: ?[]const u8) void;

/// Specification for a single argument.
pub const ArgSpec = struct {
    name: []const u8,
    short: ?u8 = null,
    long: ?[]const u8 = null,
    aliases: []const []const u8 = &.{},
    help: ?[]const u8 = null,
    value_type: ValueType = .string,
    action: ArgAction = .store,
    nargs: Nargs = .{ .exact = 1 },
    required: bool = false,
    default: ?[]const u8 = null,
    choices: []const []const u8 = &.{},
    metavar: ?[]const u8 = null,
    dest: ?[]const u8 = null,
    env_var: ?[]const u8 = null,
    positional: bool = false,
    hidden: bool = false,
    group: ?[]const u8 = null,
    deprecated: ?[]const u8 = null,
    validator: ?validation.ValidatorFn = null,
    callback: ?CallbackFn = null,
    expect: []const []const u8 = &.{},
    suggestion_hint: ?[]const u8 = null,
    custom_error_message: ?[]const u8 = null,
    decode_mode: DecodeMode = .none,
    separator: u8 = 0,
    /// Names of other arguments this arg conflicts with (cannot be used together).
    conflicts_with: []const []const u8 = &.{},
    /// Names of other arguments that MUST also be present when this arg is given.
    requires: []const []const u8 = &.{},
    /// Conditions under which this argument becomes required.
    required_if: []const RequiredIf = &.{},
    /// Long-option prefix captured by `addPrefixOption` (for example `--with-`).
    /// When set, `--<prefix><suffix>` stores `<suffix>` under the destination.
    prefix: ?[]const u8 = null,
    /// Fixed value stored instead of the captured suffix for prefix options.
    prefix_store_value: ?[]const u8 = null,

    /// Get the destination name for storing the value.
    pub fn getDestination(self: *const ArgSpec) []const u8 {
        return self.dest orelse self.long orelse self.name;
    }

    /// Check if this argument is a flag (no value required).
    pub fn isFlag(self: *const ArgSpec) bool {
        return self.action == .store_true or self.action == .store_false or
            self.action == .count or self.action == .help or self.action == .version;
    }

    /// Check if this argument is optional.
    pub fn isOptional(self: *const ArgSpec) bool {
        return !self.required and self.default != null;
    }

    /// Get the metavar for help text.
    pub fn getMetavar(self: *const ArgSpec) []const u8 {
        return self.metavar orelse self.value_type.typeName();
    }

    /// Check if this argument has choices.
    pub fn hasChoices(self: *const ArgSpec) bool {
        return self.choices.len > 0;
    }

    /// Returns true when the specification satisfies its structural invariants
    /// (non-empty names, long names, metavars, destinations, environment
    /// variables, aliases, choices and expected values).
    pub fn isValid(self: *const ArgSpec) bool {
        // Validate on a stack-backed allocator so the common path stays
        // allocation-free; fall back only for unusually large schemas.
        var scratch: [4096]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&scratch);
        var issues = z.validate(ArgSpecSchema, fba.allocator(), self.*, .{}) catch |err| switch (err) {
            error.OutOfMemory => return self.isValidHeap(),
        };
        defer issues.deinit();
        return issues.isEmpty();
    }

    fn isValidHeap(self: *const ArgSpec) bool {
        var issues = z.validate(ArgSpecSchema, std.heap.page_allocator, self.*, .{}) catch return false;
        defer issues.deinit();
        return issues.isEmpty();
    }
};

/// Internal schema for the structural invariants of `ArgSpec`. Fields without
/// a schema keep their struct-level defaults because of `partial`.
const ArgSpecSchema = z.object(ArgSpec, .{
    .name = z.string(.{ .min = 1 }),
    .long = z.optional(z.string(.{ .min = 1 })),
    .metavar = z.optional(z.string(.{ .min = 1 })),
    .dest = z.optional(z.string(.{ .min = 1 })),
    .env_var = z.optional(z.string(.{ .min = 1 })),
    .aliases = z.array(z.string(.{ .min = 1 }), .{}),
    .choices = z.array(z.string(.{ .min = 1 }), .{}),
    .expect = z.array(z.string(.{ .min = 1 }), .{}),
}, .{ .partial = true });

/// Specification for a subcommand.
pub const SubcommandSpec = struct {
    name: []const u8,
    help: ?[]const u8 = null,
    aliases: []const []const u8 = &.{},
    args: []const ArgSpec = &.{},
    subcommands: []const SubcommandSpec = &.{},
    hidden: bool = false,

    /// Check if the given name matches this subcommand.
    pub fn matches(self: *const SubcommandSpec, name: []const u8) bool {
        if (utils.eql(self.name, name)) return true;
        for (self.aliases) |alias| {
            if (utils.eql(alias, name)) return true;
        }
        return false;
    }
};

/// Specification for an argument group.
pub const ArgumentGroup = struct {
    name: []const u8,
    description: ?[]const u8 = null,
    exclusive: bool = false,
    required: bool = false,
};

/// Full command specification.
pub const CommandSpec = struct {
    name: []const u8,
    version: ?[]const u8 = null,
    description: ?[]const u8 = null,
    args: []const ArgSpec = &.{},
    groups: []const ArgumentGroup = &.{},
    subcommands: []const SubcommandSpec = &.{},
    epilog: ?[]const u8 = null,
    allow_interspersed: bool = true,
    add_help: bool = true,
    add_version: bool = true,
    /// Groups of mutually exclusive argument names.
    /// Each inner slice is one exclusion group: at most one arg from that group
    /// may be provided at parse time.
    mutual_exclusions: []const []const []const u8 = &.{},

    /// Check if command has subcommands.
    pub fn hasSubcommands(self: *const CommandSpec) bool {
        return self.subcommands.len > 0;
    }
};

/// Builder for creating argument schemas with fluent API.
pub const SchemaBuilder = struct {
    allocator: std.mem.Allocator,
    name: []const u8,
    version: ?[]const u8 = null,
    description: ?[]const u8 = null,
    args: std.ArrayList(ArgSpec),
    subcommands: std.ArrayList(SubcommandSpec),
    epilog: ?[]const u8 = null,
    add_help: bool = true,
    add_version: bool = true,

    pub fn init(allocator: std.mem.Allocator, name: []const u8) SchemaBuilder {
        return .{
            .allocator = allocator,
            .name = name,
            .args = .empty,
            .subcommands = .empty,
        };
    }

    pub fn deinit(self: *SchemaBuilder) void {
        self.args.deinit(self.allocator);
        self.subcommands.deinit(self.allocator);
    }

    pub fn setVersion(self: *SchemaBuilder, ver: []const u8) *SchemaBuilder {
        self.version = ver;
        return self;
    }

    pub fn setDescription(self: *SchemaBuilder, desc: []const u8) *SchemaBuilder {
        self.description = desc;
        return self;
    }

    pub fn setEpilog(self: *SchemaBuilder, ep: []const u8) *SchemaBuilder {
        self.epilog = ep;
        return self;
    }

    pub fn addArg(self: *SchemaBuilder, spec: ArgSpec) !*SchemaBuilder {
        try self.args.append(self.allocator, spec);
        return self;
    }

    pub fn addPositional(self: *SchemaBuilder, name: []const u8, help_text: ?[]const u8) !*SchemaBuilder {
        try self.args.append(self.allocator, .{
            .name = name,
            .help = help_text,
            .positional = true,
            .required = true,
        });
        return self;
    }

    pub fn addFlag(self: *SchemaBuilder, name: []const u8, short: ?u8, help_text: ?[]const u8) !*SchemaBuilder {
        try self.args.append(self.allocator, .{
            .name = name,
            .short = short,
            .long = name,
            .help = help_text,
            .action = .store_true,
        });
        return self;
    }

    pub fn addOption(self: *SchemaBuilder, name: []const u8, short: ?u8, help_text: ?[]const u8) !*SchemaBuilder {
        try self.args.append(self.allocator, .{
            .name = name,
            .short = short,
            .long = name,
            .help = help_text,
        });
        return self;
    }

    pub fn addSubcommand(self: *SchemaBuilder, spec: SubcommandSpec) !*SchemaBuilder {
        try self.subcommands.append(self.allocator, spec);
        return self;
    }

    pub fn build(self: *SchemaBuilder) CommandSpec {
        return .{
            .name = self.name,
            .version = self.version,
            .description = self.description,
            .args = self.args.items,
            .subcommands = self.subcommands.items,
            .epilog = self.epilog,
            .add_help = self.add_help,
            .add_version = self.add_version,
        };
    }
};

test "ArgSpec.isValid accepts a valid specification" {
    const spec = ArgSpec{
        .name = "output",
        .short = 'o',
        .long = "output",
    };
    try std.testing.expect(spec.isValid());
}

test "ArgSpec.isValid rejects an empty name" {
    const spec = ArgSpec{ .name = "" };
    try std.testing.expect(!spec.isValid());
}

test "ArgSpec.isValid rejects empty entries in lists" {
    const empty_long = ArgSpec{ .name = "output", .long = "" };
    try std.testing.expect(!empty_long.isValid());

    const empty_alias = ArgSpec{
        .name = "output",
        .aliases = &[_][]const u8{ "o", "" },
    };
    try std.testing.expect(!empty_alias.isValid());

    const empty_choice = ArgSpec{
        .name = "mode",
        .choices = &[_][]const u8{ "fast", "" },
    };
    try std.testing.expect(!empty_choice.isValid());

    const empty_expect = ArgSpec{
        .name = "value",
        .expect = &[_][]const u8{""},
    };
    try std.testing.expect(!empty_expect.isValid());
}

test "ArgSpec.getDestination" {
    const spec1 = ArgSpec{ .name = "verbose", .long = "verbose", .dest = "is_verbose" };
    try std.testing.expectEqualStrings("is_verbose", spec1.getDestination());

    const spec2 = ArgSpec{ .name = "output", .long = "output" };
    try std.testing.expectEqualStrings("output", spec2.getDestination());

    const spec3 = ArgSpec{ .name = "file", .positional = true };
    try std.testing.expectEqualStrings("file", spec3.getDestination());

    const spec4 = ArgSpec{ .name = "item", .aliases = &[_][]const u8{"i"} };
    try std.testing.expectEqualStrings("item", spec4.getDestination());
}

test "ArgSpec.isFlag" {
    const flag = ArgSpec{ .name = "verbose", .action = .store_true };
    try std.testing.expect(flag.isFlag());

    const option = ArgSpec{ .name = "output", .action = .store };
    try std.testing.expect(!option.isFlag());

    const counter = ArgSpec{ .name = "verbosity", .action = .count };
    try std.testing.expect(counter.isFlag());

    const help_action = ArgSpec{ .name = "help", .action = .help };
    try std.testing.expect(help_action.isFlag());
}

test "ArgSpec.isOptional" {
    const optional = ArgSpec{ .name = "config", .default = "config.yml" };
    try std.testing.expect(optional.isOptional());

    const required = ArgSpec{ .name = "input", .required = true };
    try std.testing.expect(!required.isOptional());
}

test "ArgSpec.getMetavar" {
    const with_metavar = ArgSpec{ .name = "file", .metavar = "FILE" };
    try std.testing.expectEqualStrings("FILE", with_metavar.getMetavar());

    const without_metavar = ArgSpec{ .name = "count", .value_type = .int };
    try std.testing.expectEqualStrings("INT", without_metavar.getMetavar());
}

test "ArgSpec.hasChoices" {
    const with_choices = ArgSpec{
        .name = "level",
        .choices = &[_][]const u8{ "debug", "info", "warn" },
    };
    try std.testing.expect(with_choices.hasChoices());

    const without_choices = ArgSpec{ .name = "output" };
    try std.testing.expect(!without_choices.hasChoices());
}

test "SubcommandSpec.matches" {
    const sub = SubcommandSpec{
        .name = "install",
        .aliases = &[_][]const u8{ "i", "add" },
    };

    try std.testing.expect(sub.matches("install"));
    try std.testing.expect(sub.matches("i"));
    try std.testing.expect(sub.matches("add"));
    try std.testing.expect(!sub.matches("remove"));
}

test "CommandSpec.hasSubcommands" {
    const with_subs = CommandSpec{
        .name = "git",
        .subcommands = &[_]SubcommandSpec{.{ .name = "clone" }},
    };
    try std.testing.expect(with_subs.hasSubcommands());

    const without_subs = CommandSpec{ .name = "simple" };
    try std.testing.expect(!without_subs.hasSubcommands());
}

test "SchemaBuilder basic usage" {
    const allocator = std.testing.allocator;

    var builder = SchemaBuilder.init(allocator, "myapp");
    defer builder.deinit();

    _ = builder.setVersion("1.0.0").setDescription("A test application");
    _ = try builder.addFlag("verbose", 'v', "Enable verbose output");
    _ = try builder.addOption("output", 'o', "Output file");
    _ = try builder.addPositional("input", "Input file");

    const spec = builder.build();

    try std.testing.expectEqualStrings("myapp", spec.name);
    try std.testing.expectEqualStrings("1.0.0", spec.version.?);
    try std.testing.expectEqual(@as(usize, 3), spec.args.len);
}

test "SchemaBuilder with subcommand" {
    const allocator = std.testing.allocator;

    var builder = SchemaBuilder.init(allocator, "cli");
    defer builder.deinit();

    _ = try builder.addSubcommand(.{
        .name = "init",
        .help = "Initialize project",
    });

    const spec = builder.build();
    try std.testing.expect(spec.hasSubcommands());
    try std.testing.expectEqual(@as(usize, 1), spec.subcommands.len);
}

test "SchemaBuilder with epilog" {
    const allocator = std.testing.allocator;

    var builder = SchemaBuilder.init(allocator, "app");
    defer builder.deinit();

    _ = builder.setEpilog("For more info, visit example.com");
    const spec = builder.build();

    try std.testing.expectEqualStrings("For more info, visit example.com", spec.epilog.?);
}
