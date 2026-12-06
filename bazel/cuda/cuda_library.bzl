load("//bazel/cuda/private:compile.bzl", _cuda_library = "cuda_library")

def cuda_library(name, target_compatible_with = [], **kwargs):
    """Compiles .cu files with nvcc; result is consumable as a cc_library.

    Supports common cc_library attributes (srcs, hdrs, textual_hdrs, deps,
    implementation_deps, data, additional_compiler_inputs,
    additional_linker_inputs, includes, defines, local_defines, include_prefix,
    strip_include_prefix, linkopts, alwayslink, linkstatic), plus:
        copts: flags passed to nvcc directly.
        host_copts: flags passed to the host compiler via -Xcompiler.
        ptxasopts: flags passed to ptxas via -Xptxas.
        archs: CUDA archs; defaults to --//bazel/cuda:archs.
    """
    _cuda_library(
        name = name,
        target_compatible_with = (target_compatible_with or []) + ["@platforms//os:linux"],
        **kwargs
    )
