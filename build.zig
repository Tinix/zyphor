const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "zyphor",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run Zyphor: the REPL, or a file given after --");
    run_step.dependOn(&run_cmd.step);

    const exe_tests = b.addTest(.{ .root_module = exe.root_module });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_exe_tests.step);

    // Every example must run and print its expected result.
    const examples = [_]struct { path: []const u8, output: []const u8 }{
        .{ .path = "examples/arithmetic.zy", .output = "20.5\n" },
        .{ .path = "examples/closures.zy", .output = "\"zyphor: many times\"\n" },
        .{ .path = "examples/factorial.zy", .output = "3628800\n" },
        .{ .path = "examples/loop.zy", .output = "4500\n" },
    };
    for (examples) |example| {
        const run_example = b.addRunArtifact(exe);
        run_example.addFileArg(b.path(example.path));
        run_example.expectStdOutEqual(example.output);
        test_step.dependOn(&run_example.step);
    }
}
