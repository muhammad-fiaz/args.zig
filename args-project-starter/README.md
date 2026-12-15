# args.zig Starter Project

Demo CLI using [args.zig](https://github.com/muhammad-fiaz/args.zig) v0.1.0.

## Prerequisites

- Zig 0.17.0+

## Setup

The dependency in `build.zig.zon` points at the parent checkout (`.path = ".."`) so the
starter builds from a clone of this repository. To use the published release instead, run:

```bash
zig fetch --save https://github.com/muhammad-fiaz/args.zig/archive/refs/tags/0.1.0.tar.gz
```

Then build:

```bash
zig build
```

## Run

```bash
# Run with required positional argument
zig build run -- input.txt

# Run with flags
zig build run -- --verbose -n Alice input.txt

# No args shows help automatically
zig build run
```

When a required argument is missing, args.zig automatically prints the help text and exits with error code. No raw stack traces.

## Usage

```
demo [OPTIONS] <file>

ARGUMENTS:
    <file>      Input file to process [required]

OPTIONS:
    -v, --verbose           Verbose output
    -n, --name <STRING>     Your name [default: World]
    -h, --help              Print help
    -V, --version           Print version
```
