//! gran: writes the levels of a gran (Norway spruce) as a Wavefront OBJ, one object
//! per level, each level one closed mesh (the union of its 6 fronds), plus the stem.
//!
//!   zig run tools/gran/main.zig -- [--preset NAME] [--n N] [--w W] [--t T]
//!       [--d D] [--dt DT] [--kt KT] [--ts TS] [--no-stem] [--out FILE]
//!
//! A preset sets every value, and the flags after it change single ones. With no
//! --out it writes to stdout. Counts go to stderr. `--list` prints the presets.

const std = @import("std");
const Io = std.Io;
const mesh = @import("mesh.zig");

const usage =
    \\usage: gran [--preset NAME] [--n N] [--w W] [--t T] [--d D] [--dt DT]
    \\            [--kt KT] [--ts TS] [--no-stem] [--out FILE] [--list]
    \\
    \\  --preset  start from a preset (default perfect-xmas; --list shows them)
    \\  --n       levels, 2..32
    \\  --w       frond width, a share of its length
    \\  --t       frond thickness, a share of its width
    \\  --d       droop at the bottom level
    \\  --dt      droop at the centre level and above (negative bends tips up)
    \\  --kt      top shrink: in the top share each level is kt of the one under it
    \\  --ts      top share of the levels, 0..1
    \\  --no-stem leave the stem out
    \\  --out     write the OBJ here instead of stdout
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var p: mesh.Params = .{};
    var preset_name: []const u8 = mesh.presets[0].name;
    var with_stem = true;
    var out_path: ?[]const u8 = null;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (eql(a, "--help") or eql(a, "-h")) {
            std.debug.print(usage, .{});
            return;
        }
        if (eql(a, "--list")) {
            for (mesh.presets) |pr| std.debug.print("{s}: n={d} w={d} t={d} d={d} dt={d} kt={d} ts={d}\n", .{ pr.name, pr.p.n, pr.p.w, pr.p.t, pr.p.d, pr.p.dt, pr.p.kt, pr.p.ts });
            return;
        }
        if (eql(a, "--no-stem")) {
            with_stem = false;
            continue;
        }
        if (i + 1 >= args.len) fail("{s} needs a value\n{s}", .{ a, usage });
        i += 1;
        const v = args[i];
        if (eql(a, "--preset")) {
            p = mesh.preset(v) orelse fail("no preset {s} (try --list)\n", .{v});
            preset_name = v;
        } else if (eql(a, "--out")) {
            out_path = v;
        } else if (eql(a, "--n")) {
            p.n = std.fmt.parseInt(u32, v, 10) catch fail("--n {s}: not a whole number\n", .{v});
            preset_name = "custom";
        } else {
            const f = std.fmt.parseFloat(f32, v) catch fail("{s} {s}: not a number\n", .{ a, v });
            if (eql(a, "--w")) p.w = f else if (eql(a, "--t")) p.t = f else if (eql(a, "--d")) p.d = f else if (eql(a, "--dt")) p.dt = f else if (eql(a, "--kt")) p.kt = f else if (eql(a, "--ts")) p.ts = f else fail("unknown flag {s}\n{s}", .{ a, usage });
            preset_name = "custom";
        }
    }
    p.check() catch fail("out of range: n 2..{d}, w t kt > 0, ts 0..1\n", .{mesh.max_levels});

    var buf: [64 * 1024]u8 = undefined;
    var file: ?Io.File = null;
    defer if (file) |f| f.close(io);
    var fw: Io.File.Writer = if (out_path) |path| blk: {
        file = try Io.Dir.cwd().createFile(io, path, .{});
        break :blk .init(file.?, io, &buf);
    } else .init(.stdout(), io, &buf);
    const w = &fw.interface;

    const l = mesh.layout(p);
    try w.print("# gran: {s} n={d} w={d} t={d} d={d} dt={d} kt={d} ts={d}\n", .{ preset_name, p.n, p.w, p.t, p.d, p.dt, p.kt, p.ts });
    try w.print("# y up, metres; each level is one closed mesh, the union of its 6 fronds\n", .{});

    var base: u32 = 1; // OBJ indices count from 1 across the file
    var total: usize = 0;
    for (0..l.n) |li| {
        var m: mesh.Mesh = .{};
        defer m.deinit(init.gpa);
        try mesh.level(init.gpa, l, p, li, &m);
        try w.print("o level_{d:0>2}\n# frond {d:.4} m at y {d:.4}, droop {d:.3}\n", .{ li, l.len[li], l.y[li], l.droop[li] });
        try writeMesh(w, m, base);
        base += @intCast(m.v.items.len);
        total += m.tris.items.len;
        std.debug.print("level {d:>2}: y {d:.3}  frond {d:.3}  {d} tris (6 separate fronds: {d})\n", .{ li, l.y[li], l.len[li], m.tris.items.len, 6 * 34 });
    }
    if (with_stem) {
        var m: mesh.Mesh = .{};
        defer m.deinit(init.gpa);
        try mesh.stem(init.gpa, l, &m);
        try w.print("o stem\n", .{});
        try writeMesh(w, m, base);
        total += m.tris.items.len;
        std.debug.print("stem: {d} tris\n", .{m.tris.items.len});
    }
    try w.flush();
    std.debug.print("{s}: {d} levels (top {d}), {d} tris in all\n", .{ preset_name, l.n, l.n_top, total });
}

fn writeMesh(w: *Io.Writer, m: mesh.Mesh, base: u32) !void {
    for (m.v.items) |v| try w.print("v {d:.5} {d:.5} {d:.5}\n", .{ v[0], v[1], v[2] });
    for (m.tris.items) |t| try w.print("f {d} {d} {d}\n", .{ t[0] + base, t[1] + base, t[2] + base });
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

/// Bad input: say why and stop, without a stack trace.
fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print(fmt, args);
    std.process.exit(2);
}
