const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The importable module. A consumer wires it in with:
    //
    //     const dep = b.dependency("hkm_string", .{ .target = target, .optimize = optimize });
    //     exe.root_module.addImport("hkm_string", dep.module("hkm_string"));
    //
    // or, for a sibling checkout with no package manager involved:
    //
    //     const hkm_string = b.createModule(.{
    //         .root_source_file = b.path("../hkm-string/src/root.zig"),
    //         .target = target, .optimize = optimize,
    //     });
    //     exe.root_module.addImport("hkm_string", hkm_string);
    //
    // Either way the call site reads `hkm_string.strtoupper(a, s)` and
    // `hkm_string.String.from(a, s)`. Package, module, repository and the
    // installed library all carry the one name.
    const hkm_string = b.addModule("hkm_string", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // A static library is NOT the delivery vehicle here — a pure-Zig module is
    // imported as source so the optimiser can see through it. The artifact
    // exists only for consumers linking from another language; `zig build`
    // installs it, nothing in this repo depends on it.
    const lib = b.addLibrary(.{
        .name = "hkmstring",
        .linkage = .static,
        .root_module = hkm_string,
    });
    b.installArtifact(lib);

    // `zig build test` — rooted at src/root.zig so EVERY file is analysed,
    // including ones no test happens to call. Zig only compiles what is
    // referenced; a file left out of the root is a file whose compile errors
    // nobody sees. test/ holds the PHP-parity suites.
    const unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const parity_module = b.createModule(.{
        .root_source_file = b.path("test/parity.zig"),
        .target = target,
        .optimize = optimize,
    });
    parity_module.addImport("hkm_string", hkm_string);
    const parity_tests = b.addTest(.{ .root_module = parity_module });

    const test_step = b.step("test", "Run the unit and PHP-parity tests");
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);
    test_step.dependOn(&b.addRunArtifact(parity_tests).step);

    // `zig build example` — the runnable tour every README example comes from.
    // It runs under a leak-checking allocator, so it also proves the snippets
    // free what they own.
    const example_module = b.createModule(.{
        .root_source_file = b.path("examples/tour.zig"),
        .target = target,
        .optimize = optimize,
    });
    example_module.addImport("hkm_string", hkm_string);
    const example = b.addExecutable(.{ .name = "tour", .root_module = example_module });
    const run_example = b.addRunArtifact(example);
    b.step("example", "Run the tour in examples/").dependOn(&run_example.step);

    // `zig build check -Dtarget=…` — COMPILE for a target without running it.
    const check_step = b.step("check", "Compile for the selected target without running");
    check_step.dependOn(&unit_tests.step);
    check_step.dependOn(&parity_tests.step);
    check_step.dependOn(&lib.step);
    check_step.dependOn(&example.step);
}
