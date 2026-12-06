"""The cuda_toolchain rule: binds nvcc + toolkit pieces into a Bazel toolchain."""

def _cuda_toolchain_impl(ctx):
    nvcc = ctx.file.nvcc

    return [platform_common.ToolchainInfo(
        nvcc = nvcc,
        toolkit_files = depset(ctx.files.toolkit_files + [nvcc]),
        compile_args = ctx.attr.compile_args,
        cuda_std = ctx.attr.cuda_std,
    )]

cuda_toolchain = rule(
    implementation = _cuda_toolchain_impl,
    attrs = {
        "nvcc": attr.label(
            mandatory = True,
            allow_single_file = True,
            cfg = "exec",
            doc = "The nvcc driver executable.",
        ),
        "toolkit_files": attr.label_list(
            mandatory = True,
            allow_files = True,
            cfg = "exec",
            doc = "The toolkit compiler tree: bin/, nvvm/.",
        ),
        "compile_args": attr.string_list(
            doc = "Extra nvcc flags for every cuda_library.",
        ),
        "cuda_std": attr.string(
            default = "c++23",
            doc = "C++ standard for .cu compilation (device and host passes).",
        ),
    },
)
