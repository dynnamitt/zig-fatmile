const std = @import("std");
const builtin = @import("builtin");
const rlz = @import("raylib_zig");
const zflecs = @import("zflecs");

// emscripten's default 64 KiB stack overflows in Debug web builds (zig + flecs
// frames); release builds don't check, so an overflow there corrupts memory.
const web_stack_size = "1048576";
// Rust target of gen-ffi on web; native builds for the host.
const rust_web_triple = "wasm32-unknown-emscripten";

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const is_web = target.result.os.tag == .emscripten;

    // Debug builds still get an optimised raylib (ReleaseSafe keeps its UB
    // checks): its C code isn't what we debug, and unoptimised it costs frame time. zflecs stays at `optimize`
    // so its sanitize checks keep guarding the tests.
    const raylib_optimize: std.builtin.OptimizeMode = if (optimize == .debug) .safe else optimize;
    const raylib_dep = b.dependency("raylib_zig", .{ .target = target, .optimize = raylib_optimize });
    // Flecs checks must match what flecs.h derives from NDEBUG (set only in
    // ReleaseFast/Small), or zflecs' Zig structs disagree with C's. zflecs'
    // default reads the build runner's mode (always Debug) instead of ours.
    const flecs_checks: zflecs.debug_mode = switch (optimize) {
        .debug => .sanitize,
        .safe => .debug,
        .fast, .small => .none,
    };
    // Add-ons: pipeline (pulls in system) plus the always-on os_api_impl. Log
    // only where checks run: without it a failed assert aborts silently.
    // -Dexplorer adds what the Flecs Explorer needs.
    const explorer = b.option(bool, "explorer", "Serve the Flecs Explorer on this machine (native only)") orelse false;
    if (is_web and explorer) return error.ExplorerNotOnWeb; // the server needs sockets and a thread
    const flecs_options: FlecsOptions = .{ .target = target, .optimize = optimize, .checks = flecs_checks };
    const zflecs_dep = flecsDependency(b, flecs_options, explorer);
    const flecs_lib = zflecs_dep.artifact("flecs");

    // Module graph (each arrow is an addImport):
    //   geom  — vectors, random stream, hexagon outlines, colour maths. No deps.
    //   shroom — shrooms as shapes and tris. geom.
    //   rock  — rocks as shapes, materials and tris. geom.
    //   core  — engine-agnostic: clock, frame stats, palette. geom, shroom, rock.
    //   game  — ECS components + systems. zflecs, core. No raylib.
    //   exe   — window, loop, render/, platform/. raylib, zflecs, core, game.
    // All but exe are test roots, so they run headless.
    const geom_mod = b.createModule(.{
        .root_source_file = b.path("src/geom/geom.zig"),
        .target = target,
        .optimize = optimize,
    });
    const shroom_mod = b.createModule(.{
        .root_source_file = b.path("src/shroom/shroom.zig"),
        .target = target,
        .optimize = optimize,
    });
    shroom_mod.addImport("geom", geom_mod);
    const rock_mod = b.createModule(.{
        .root_source_file = b.path("src/rock/rock.zig"),
        .target = target,
        .optimize = optimize,
    });
    rock_mod.addImport("geom", geom_mod);
    const core_mod = b.createModule(.{
        .root_source_file = b.path("src/core/core.zig"),
        .target = target,
        .optimize = optimize,
    });
    core_mod.addImport("geom", geom_mod);
    core_mod.addImport("shroom", shroom_mod);
    core_mod.addImport("rock", rock_mod);
    // Test fixture: chunk 0,0 as gen-ffi writes it (src/core/test_data.zig).
    core_mod.addAnonymousImport("chunk_0_0", .{ .root_source_file = b.path("src/core/testdata/chunk_0_0.bin") });
    // A few grown trees and the cells round chunk 0,0, likewise.
    core_mod.addAnonymousImport("trees", .{ .root_source_file = b.path("src/core/testdata/trees.bin") });
    core_mod.addAnonymousImport("undergrowth", .{ .root_source_file = b.path("src/core/testdata/undergrowth.bin") });
    // `Pose`'s and `Habit`'s fields, and the species' names and reaches, likewise.
    core_mod.addAnonymousImport("pose", .{ .root_source_file = b.path("src/core/testdata/pose.tsv") });
    core_mod.addAnonymousImport("habit", .{ .root_source_file = b.path("src/core/testdata/habit.tsv") });
    core_mod.addAnonymousImport("species", .{ .root_source_file = b.path("src/core/testdata/species.tsv") });
    core_mod.addAnonymousImport("cells_round_0_0", .{ .root_source_file = b.path("src/core/testdata/cells_round_0_0.bin") });
    // apicult's seam draw table, which gen-ffi keeps current (`drawn_table_is_current`).
    core_mod.addAnonymousImport("entangled_seam_drawn", .{ .root_source_file = b.path("src/core/testdata/entangled_seam_drawn.tsv") });

    const game_mod = gameModule(b, flecs_options, explorer, core_mod);

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    exe_mod.addImport("raylib", raylib_dep.module("raylib"));
    exe_mod.linkLibrary(raylib_dep.artifact("raylib"));
    exe_mod.addImport("zflecs", zflecs_dep.module("root"));
    exe_mod.addImport("core", core_mod);
    exe_mod.addImport("game", game_mod);
    // raylib's "Activate EMSDK" step, which installs the SDK. Everything
    // else that needs emsdk waits on this one: two activations would run
    // `emsdk update/install` concurrently in the same directory.
    const emsdk_activate: ?*std.Build.Step = if (is_web)
        findStep(&raylib_dep.artifact("raylib").step, "Activate EMSDK") orelse return error.EmsdkActivateStepNotFound
    else
        null;
    const gen_lib = try addGenerators(b, emsdk_activate);
    const config = b.addOptions();
    const threads = b.option(u8, "threads", "Flecs worker threads (native only)") orelse 0;
    if (is_web and threads > 0) return error.ThreadsNotOnWeb; // wasm threads need COOP/COEP, which Pages can't send
    config.addOption(u8, "threads", threads);
    exe_mod.addOptions("config", config);

    const run_step = b.step("run", "Build and launch the app (web: serve it with emrun)");

    if (is_web) {
        try addWebBuild(b, exe_mod, raylib_dep, emsdk_activate.?, flecs_lib, gen_lib, optimize, run_step);
    } else {
        exe_mod.addObjectFile(gen_lib);
        // Rust's std calls the _Unwind_* API even with panic=abort; this is
        // Zig's bundled LLVM libunwind, linked statically on every target.
        exe_mod.linkSystemLibrary("unwind", .{});
        const exe = b.addExecutable(.{ .name = "zig-fatmile", .root_module = exe_mod });
        b.installArtifact(exe);

        const run_cmd = b.addRunArtifact(exe);
        run_cmd.step.dependOn(b.getInstallStep());
        run_cmd.addPassthruArgs();
        run_step.dependOn(&run_cmd.step);
    }

    // Filters are compile-time in Zig: zig build test -Dtest-filter="<substring>"
    const test_filters = b.option([]const []const u8, "test-filter", "Only run tests whose name contains this") orelse &.{};
    const test_step = b.step("test", "Run unit tests (headless, native only)");
    // The game's always with the Explorer's parts, or nothing would test them.
    for ([_]*std.Build.Module{ geom_mod, shroom_mod, rock_mod, core_mod, gameModule(b, flecs_options, true, core_mod) }) |mod| {
        const tests = b.addTest(.{ .root_module = mod, .filters = test_filters });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }
}

const FlecsOptions = struct { target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, checks: zflecs.debug_mode };

/// zflecs, with the add-ons the game needs, and the Explorer's if asked for.
fn flecsDependency(b: *std.Build, o: FlecsOptions, explorer: bool) *std.Build.Dependency {
    return b.dependency("zflecs", .{
        .target = o.target,
        .optimize = o.optimize,
        .custom_build = .whitelist,
        .toggle_pipeline_addon = true,
        .toggle_log_addon = explorer or o.checks != .none,
        .toggle_rest_addon = explorer, // the server
        .toggle_json_addon = explorer,
        .toggle_meta_addon = explorer, // components' fields
        .toggle_query_dsl_addon = explorer, // its query box
        .toggle_stats_addon = explorer, // its timing panels
        .toggle_doc_addon = explorer,
        .debug_mode = o.checks,
    });
}

/// The `game` module; `explorer` as in -Dexplorer.
fn gameModule(b: *std.Build, o: FlecsOptions, explorer: bool, core_mod: *std.Build.Module) *std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/game/game.zig"),
        .target = o.target,
        .optimize = o.optimize,
    });
    const flecs = flecsDependency(b, o, explorer);
    mod.addImport("zflecs", flecs.module("root"));
    mod.addImport("core", core_mod);
    mod.linkLibrary(flecs.artifact("flecs"));
    const config = b.addOptions();
    config.addOption(bool, "explorer", explorer);
    mod.addOptions("config", config);
    return mod;
}

/// -Dtarget=wasm32-emscripten: compile the app as a static library, then let
/// emcc link it with raylib + flecs into zig-out/web/index.{html,js,wasm}.
fn addWebBuild(
    b: *std.Build,
    exe_mod: *std.Build.Module,
    raylib_dep: *std.Build.Dependency,
    emsdk_activate: *std.Build.Step,
    flecs_lib: *std.Build.Step.Compile,
    gen_lib: std.Build.LazyPath,
    optimize: std.builtin.OptimizeMode,
    run_step: *std.Build.Step,
) !void {
    const emsdk = rlz.emsdk;

    // zflecs knows nothing about emscripten: flecs.c needs the emscripten libc
    // headers (zig doesn't ship them) and the SDK must be installed first.
    // raylib's own build does the same for itself.
    const raylib_lib = raylib_dep.artifact("raylib");
    flecs_lib.root_module.addIncludePath(try emsdk.path(b, "upstream/emscripten/cache/sysroot/include"));
    flecs_lib.step.dependOn(emsdk_activate);

    const app = b.addLibrary(.{ .name = "zig-fatmile", .root_module = exe_mod });

    // No ASYNCIFY: main.zig hands frame() to emscripten_set_main_loop
    // (requestAnimationFrame), so nothing needs to unwind the stack per frame.
    var settings = emsdk.emccDefaultSettings(b.allocator, .{ .optimize = optimize });
    try settings.put("STACK_SIZE", web_stack_size);
    // What web/shell.html calls besides main: main.zig's exported getters.
    try settings.put("EXPORTED_FUNCTIONS", "_main,_fatmile_can_dig,_fatmile_can_pick_up,_fatmile_menu_open,_fatmile_mouse_locked,_fatmile_auto_walk,_fatmile_ended");
    const emcc_step = try emsdk.emccStep(b, &.{}, &.{ raylib_lib, app }, .{
        .optimize = optimize,
        .flags = emsdk.emccDefaultFlags(b.allocator, .{ .optimize = optimize, .asyncify = false }),
        .settings = settings,
        .shell_file_path = b.path("web/shell.html"),
        .install_dir = .{ .custom = "web" },
        .out_file_name = "index.html", // index.* so the folder serves as-is (GitHub Pages)
    });
    const emcc = try emccRun(emcc_step);
    if (builtin.os.tag == .windows) emcc.argv.items[0].lazy_path.lazy_path = try emsdk.path(b, "upstream/emscripten/emcc.bat");
    // Rust's emscripten std is built with wasm exception handling, so the
    // link must enable it too (raylib and flecs don't care either way).
    emcc.addFileArg(gen_lib);
    emcc.addArg("-fwasm-exceptions");
    b.getInstallStep().dependOn(emcc_step);

    const emrun = try emsdk.emrunStep(b, b.graph.path(.install_prefix, "web/index.html"), &.{});
    emrun.dependOn(emcc_step);
    run_step.dependOn(emrun);
}

/// Builds gen-ffi (the Rust chunk and tree generators, `gen-ffi/`) with cargo
/// as a static library for the host, or, given emsdk's activation step, for
/// wasm32-emscripten with emsdk's emcc, and returns a copy of the `.a`.
/// cargo runs on every build in its own `gen-ffi/target` (shared with
/// `cargo test`), so its incremental rebuilds work; a no-op takes a moment.
fn addGenerators(b: *std.Build, emsdk_activate: ?*std.Build.Step) !std.Build.LazyPath {
    const cargo = b.addSystemCommand(&.{ "cargo", "build", "-q", "--release", "--lib", "--locked", "--target-dir=gen-ffi/target", "--manifest-path=gen-ffi/Cargo.toml" });
    cargo.has_side_effects = true; // cargo decides what is stale
    const copy = b.addWriteFiles();
    copy.step.dependOn(&cargo.step);
    const activate = emsdk_activate orelse return copy.addCopyFile(b.path("gen-ffi/target/release/libgen_ffi.a"), "libgen_ffi.a");

    cargo.addArgs(&.{ "--target", rust_web_triple });
    const emsdk = rlz.emsdk;
    cargo.step.dependOn(activate);
    cargo.addArg("--config");
    cargo.addFileArg2(try emsdk.path(b, "upstream/emscripten/emcc"), .{
        .prefix = "target." ++ rust_web_triple ++ ".linker='",
        .suffix = "'",
        .make_absolute = true,
    });
    // apicult-desigual is also a cdylib, which cargo links even as a
    // dependency; that throwaway wasm has no main.
    cargo.setEnvironmentVariable("CARGO_TARGET_WASM32_UNKNOWN_EMSCRIPTEN_RUSTFLAGS", "-C link-arg=--no-entry");
    return copy.addCopyFile(b.path("gen-ffi/target/" ++ rust_web_triple ++ "/release/libgen_ffi.a"), "libgen_ffi.a");
}

/// Depth-first search of `root`'s dependencies for a step named `name`.
fn findStep(root: *std.Build.Step, name: []const u8) ?*std.Build.Step {
    for (root.dependencies.items) |dep| {
        if (std.mem.eql(u8, dep.name, name)) return dep;
        if (findStep(dep, name)) |found| return found;
    }
    return null;
}

/// emccStep's emcc Run step (its first Run dependency), to add arguments to.
/// On Windows emcc.py can't be spawned directly, so the caller points it at
/// emcc.bat, as raylib-zig's (private) fixEmccOnWindows does. Fails loudly if
/// the layout ever changes.
fn emccRun(emcc_step: *std.Build.Step) !*std.Build.Step.Run {
    for (emcc_step.dependencies.items) |dep| {
        if (dep.cast(std.Build.Step.Run)) |run| return run;
    }
    return error.EmccRunStepNotFound;
}
