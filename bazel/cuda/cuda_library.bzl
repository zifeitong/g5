load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("//bazel/cuda/private:compile.bzl", "cuda_objects")

def cuda_library(
        name,
        srcs = [],
        hdrs = [],
        textual_hdrs = [],
        deps = [],
        implementation_deps = [],
        additional_compiler_inputs = [],
        includes = [],
        defines = [],
        local_defines = [],
        include_prefix = None,
        strip_include_prefix = None,
        copts = [],
        host_copts = [],
        ptxasopts = [],
        archs = [],
        target_compatible_with = [],
        **kwargs):
    """Compiles .cu files with nvcc; result is consumable as a cc_library.

    Attributes not listed here are as in cc_library.

    Args:
        copts: flags passed to nvcc directly.
        host_copts: flags passed to the host compiler via -Xcompiler.
        ptxasopts: flags passed to ptxas via -Xptxas.
        archs: CUDA archs; defaults to --//bazel/cuda:archs.
        **kwargs: passed to the final cc_library; exec_compatible_with,
            exec_properties, features, tags, testonly, and toolchains also apply
            to the private targets. linkstatic defaults to True.
    """
    kwargs.setdefault("linkstatic", True)
    compatible_with = target_compatible_with + ["@platforms//os:linux"]
    private_kwargs = {
        k: kwargs[k]
        for k in ["exec_compatible_with", "exec_properties", "features", "tags", "testonly", "toolchains"]
        if k in kwargs
    } | {
        "target_compatible_with": compatible_with,
        "visibility": ["//visibility:private"],
    }
    headers_name = name + "_cuda_headers"
    objects_name = name + "_cuda_objs"

    # Share cc_library's headers between nvcc and C++ consumers.
    cc_library(
        name = headers_name,
        hdrs = hdrs,
        textual_hdrs = textual_hdrs,
        deps = deps + [Label("//bazel/cuda:headers")],
        additional_compiler_inputs = additional_compiler_inputs,
        includes = includes,
        defines = defines,
        include_prefix = include_prefix,
        strip_include_prefix = strip_include_prefix,
        **private_kwargs
    )
    cuda_objects(
        name = objects_name,
        srcs = srcs,
        deps = [":" + headers_name] + implementation_deps,
        additional_compiler_inputs = additional_compiler_inputs,
        local_defines = local_defines,
        copts = copts,
        host_copts = host_copts,
        ptxasopts = ptxasopts,
        archs = archs,
        **private_kwargs
    )
    cc_library(
        name = name,
        srcs = [":" + objects_name],
        deps = [":" + headers_name, Label("//bazel/cuda:cudart_static")],
        implementation_deps = implementation_deps,
        additional_compiler_inputs = additional_compiler_inputs,
        local_defines = local_defines,
        target_compatible_with = compatible_with,
        **kwargs
    )
