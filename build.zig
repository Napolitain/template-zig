const std = @import("std");

pub fn build(b: *std.Build) void {
    // Target defaults to the host CPU (native).
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const release = optimize != .debug;

    const mod = b.addModule("template", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "template",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = release,
            .imports = &.{.{ .name = "template", .module = mod }},
        }),
    });
    // LTO needs LLD, which cannot link Mach-O.
    if (release and target.result.ofmt != .macho) exe.lto = .full;
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run the app").dependOn(&run_cmd.step);

    // Property and fuzz tests exercise the public API; minish is only linked here.
    const minish = b.dependency("minish", .{ .target = target, .optimize = optimize });
    const api_tests = b.addTest(.{
        .name = "api_tests",
        .use_llvm = true, // the self-hosted backend has no fuzzing instrumentation
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/greet.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "template", .module = mod },
                .{ .name = "minish", .module = minish.module("minish") },
            },
        }),
    });

    const mutation = b.createModule(.{
        .root_source_file = b.path("tools/mutation.zig"),
        .target = b.graph.host,
    });

    // check compiles every test without running it; test also runs them.
    const check_step = b.step("check", "Compile the app and tests without running them");
    const test_step = b.step("test", "Run unit, property and fuzz tests (add --fuzz to fuzz continuously)");
    check_step.dependOn(&exe.step);
    for ([_]*std.Build.Step.Compile{
        b.addTest(.{ .root_module = mod }),
        b.addTest(.{ .root_module = exe.root_module }),
        b.addTest(.{ .name = "mutation_tests", .root_module = mutation }),
        api_tests,
    }) |tests| {
        check_step.dependOn(&tests.step);
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }

    // Mutation testing: works on a copy in .zig-cache/mutation, fails if any mutant survives.
    const mutate = b.addRunArtifact(b.addExecutable(.{ .name = "mutation", .root_module = mutation }));
    mutate.stdio = .inherit;
    mutate.addFileArg(.zig_exe);
    b.step("mutation", "Run mutation testing on src/").dependOn(&mutate.step);

    // Bounded fuzzing: zig build fuzz -Dfuzz-limit=1M, fails if an input crashes a fuzz test.
    const fuzz_limit = b.option([]const u8, "fuzz-limit", "Inputs per fuzz test (default 100K)") orelse "100K";
    const fuzz = b.addRunArtifact(b.addExecutable(.{
        .name = "fuzz",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/fuzz.zig"),
            .target = b.graph.host,
        }),
    }));
    fuzz.stdio = .inherit;
    fuzz.addFileArg(.zig_exe);
    fuzz.addArg(fuzz_limit);
    b.step("fuzz", "Fuzz for a limited number of inputs").dependOn(&fuzz.step);

    // Coverage via kcov: zig build coverage → zig-out/coverage/index.html, fails below -Dcoverage-min.
    // kcov needs LLVM-emitted DWARF, so build a dedicated test binary with the LLVM backend.
    const coverage_min = b.option([]const u8, "coverage-min", "Minimum line coverage % (default 80)") orelse "80";
    const cov_tests = b.addTest(.{ .root_module = mod, .use_llvm = true });
    const cov = b.addSystemCommand(&.{ "kcov", "--clean", "--include-pattern=/src/" });
    cov.stdio = .inherit; // test output straight through, not reported as a failed command
    const cov_dir = cov.addOutputDirectoryArg("coverage");
    cov.addArtifactArg(cov_tests);

    const cov_check = b.addRunArtifact(b.addExecutable(.{
        .name = "coverage_check",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/coverage_check.zig"),
            .target = b.graph.host,
        }),
    }));
    cov_check.addDirectoryArg(cov_dir);
    cov_check.addArgs(&.{ cov_tests.name, coverage_min });

    const cov_step = b.step("coverage", "Run tests under kcov and check the coverage minimum");
    cov_step.dependOn(&b.addInstallDirectory(.{ .source_dir = cov_dir, .install_dir = .prefix, .install_subdir = "coverage" }).step);
    cov_step.dependOn(&cov_check.step);
}
