load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_cc//cc:action_names.bzl", "ACTION_NAMES")
load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")

visibility(["//bazel/cuda/..."])

_CUDA_TOOLCHAIN_TYPE = "//bazel/cuda/toolchain:toolchain_type"

# Host-toolchain features not supported by nvcc's host pass.
_UNSUPPORTED_HOST_FEATURES = [
    "module_maps",
    "layering_check",
    "parse_headers",
    "cpp_modules",
    "thin_lto",
    "full_lto",
    "per_object_debug_info",
]

def _host_feature_configuration(ctx, cc_toolchain):
    return cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features + _UNSUPPORTED_HOST_FEATURES,
    )

def _expand_flags(ctx, attr_name, flags, targets = None):
    if targets == None:
        targets = ctx.attr.additional_compiler_inputs
    result = []
    for flag in flags:
        expanded = ctx.expand_location(flag, targets = targets)
        result.extend(ctx.tokenize(ctx.expand_make_variables(attr_name, expanded, {})))
    return result

def _expand_defines(ctx, attr_name, defines):
    result = []
    for define in defines:
        expanded = ctx.expand_location(define, targets = ctx.attr.additional_compiler_inputs)
        tokens = ctx.tokenize(ctx.expand_make_variables(attr_name, expanded, {}))
        if len(tokens) != 1:
            fail("{} entry must expand to one token: {}".format(attr_name, define))
        result.append(tokens[0])
    return result

def _package_includes(ctx):
    if not ctx.attr.includes:
        return []
    pkg = paths.join(ctx.label.workspace_root, ctx.label.package)
    result = []
    for inc in ctx.attr.includes:
        expanded = ctx.expand_make_variables("includes", inc, {})
        rel = paths.normalize(paths.join(pkg, expanded))
        result.append(rel)
        result.append(paths.normalize(paths.join(ctx.bin_dir.path, rel)))
    return result

def _host_compile_flags(ctx, feature_configuration, cc_toolchain, cuda_std, host_copts):
    compile_variables = cc_common.create_compile_variables(
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        user_compile_flags = (
            ctx.fragments.cpp.copts +
            ctx.fragments.cpp.cxxopts +
            ["-std=" + cuda_std] +
            host_copts
        ),
        use_pic = True,
    )
    return cc_common.get_memory_inefficient_command_line(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
        variables = compile_variables,
    )

def _generate_code_flags(archs):
    flags = []
    for arch in archs:
        if arch.startswith("sm_"):
            virtual = "compute_" + arch[len("sm_"):]
            flags.append("--generate-code=arch={},code={}".format(virtual, arch))
        elif arch.startswith("compute_"):
            flags.append("--generate-code=arch={},code={}".format(arch, arch))
        else:
            fail("bad CUDA arch: " + arch)
    return flags

def _quote_tool_option(flag):
    # nvcc splits comma-separated options and unquotes twice; escape both passes.
    for _ in range(2):
        flag = flag.replace("\\", "\\\\").replace('"', '\\"')
    return '"' + flag + '"'

def _quote_include_option(path):
    return _quote_tool_option("-iquote" + path)

def _define_option(define):
    return "-Xcompiler=" + _quote_tool_option("-D" + define)

def _prepare_cuda_compilation(
        ctx,
        cuda_toolchain,
        cc_toolchain,
        compilation_context,
        archs):
    """Prepares the arguments and inputs shared by a target's compile actions."""
    feature_configuration = _host_feature_configuration(ctx, cc_toolchain)
    host_compiler = cc_common.get_tool_for_action(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
    )
    host_copts = _expand_flags(ctx, "host_copts", ctx.attr.host_copts)
    host_flags = _host_compile_flags(ctx, feature_configuration, cc_toolchain, cuda_toolchain.cuda_std, host_copts)

    nvcc_copts = ctx.attr._copts[BuildSettingInfo].value + _expand_flags(ctx, "copts", ctx.attr.copts)
    for flag in nvcc_copts + host_copts:
        if flag in ("-std", "--std") or flag.startswith("-std=") or flag.startswith("--std="):
            fail("cannot override C++ standard with {}: cuda_library is pinned to -std={} by the CUDA toolchain".format(
                flag,
                cuda_toolchain.cuda_std,
            ))
    is_dbg = ctx.var["COMPILATION_MODE"] == "dbg"
    if is_dbg:
        nvcc_copts = [f for f in nvcc_copts if f not in ("-lineinfo", "--generate-line-info")]

    args = ctx.actions.args()

    args.add("-ccbin=" + host_compiler)
    args.add("-std=" + cuda_toolchain.cuda_std)
    args.add_all(_generate_code_flags(archs))
    args.add_all(cuda_toolchain.compile_args)
    if is_dbg:
        args.add("-G")

    args.add_all(compilation_context.includes, before_each = "-I")
    args.add_all(
        compilation_context.quote_includes,
        map_each = _quote_include_option,
        format_each = "-Xcompiler=%s",
    )
    args.add_all(compilation_context.system_includes, before_each = "-isystem")
    args.add_all(compilation_context.external_includes, before_each = "-isystem")

    # Demote nvcc.profile's implicit -I$(TOP)/include to -isystem after target headers.
    args.add("-isystem", cuda_toolchain.nvcc.dirname + "/../include")
    args.add_all(compilation_context.defines, map_each = _define_option)
    args.add_all(_expand_defines(ctx, "local_defines", ctx.attr.local_defines), map_each = _define_option)

    args.add_all(host_flags, map_each = _quote_tool_option, format_each = "-Xcompiler=%s")

    args.add_all(nvcc_copts)
    args.add_all(
        _expand_flags(ctx, "ptxasopts", ctx.attr.ptxasopts),
        map_each = _quote_tool_option,
        format_each = "-Xptxas=%s",
    )

    inputs = depset(
        direct = ctx.files.additional_compiler_inputs,
        transitive = [
            compilation_context.headers,
            cuda_toolchain.toolkit_files,
            cc_toolchain.all_files,
        ],
    )
    return struct(args = args, inputs = inputs)

def _compile_cuda_object(ctx, cuda_toolchain, compilation, src):
    """Compiles one .cu file to an object file. Returns the object File."""
    # Preserve package paths and keep external repositories in a separate namespace.
    relative = ("external/" + src.short_path[3:]) if src.short_path.startswith("../") else ("workspace/" + src.short_path)
    obj = ctx.actions.declare_file(
        "_objs/{}/{}.pic.o".format(ctx.label.name, relative.removesuffix(".cu")),
    )
    args = ctx.actions.args()
    args.add("-c", src)
    args.add("-o", obj)

    ctx.actions.run(
        mnemonic = "CudaCompile",
        progress_message = "Compiling CUDA " + src.short_path,
        executable = cuda_toolchain.nvcc,
        arguments = [args, compilation.args],
        inputs = depset([src], transitive = [compilation.inputs]),
        outputs = [obj],
        toolchain = Label(_CUDA_TOOLCHAIN_TYPE),
    )
    return obj

def _cuda_library_impl(ctx):
    cc_toolchain = find_cc_toolchain(ctx)

    cu_srcs = []
    private_hdrs = []
    for f in ctx.files.srcs:
        if f.extension == "cu":
            cu_srcs.append(f)
        else:
            private_hdrs.append(f)

    # Export headers and module maps directly on this target for layering_check,
    # without trying to parse .cuh headers as plain C++.
    header_feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features + ["parse_headers"],
    )
    public_compilation_context, _ = cc_common.compile(
        actions = ctx.actions,
        feature_configuration = header_feature_configuration,
        cc_toolchain = cc_toolchain,
        public_hdrs = ctx.files.hdrs,
        private_hdrs = private_hdrs,
        textual_hdrs = ctx.files.textual_hdrs,
        system_includes = _package_includes(ctx),
        defines = _expand_defines(ctx, "defines", ctx.attr.defines),
        include_prefix = ctx.attr.include_prefix or None,
        strip_include_prefix = ctx.attr.strip_include_prefix or None,
        compilation_contexts = [
            dep[CcInfo].compilation_context
            for dep in ctx.attr.deps + [ctx.attr._cuda_headers]
        ],
        name = ctx.label.name,
    )

    objects = []
    if cu_srcs:
        cuda_toolchain = ctx.toolchains[_CUDA_TOOLCHAIN_TYPE]
        archs = ctx.attr.archs or ctx.attr._default_archs[BuildSettingInfo].value
        if not archs:
            fail("no CUDA archs: set --//bazel/cuda:archs or the archs attribute")

        nvcc_compilation_context = cc_common.merge_compilation_contexts(
            compilation_contexts = [public_compilation_context] + [
                dep[CcInfo].compilation_context
                for dep in ctx.attr.implementation_deps
            ],
        )
        compilation = _prepare_cuda_compilation(
            ctx,
            cuda_toolchain,
            cc_toolchain,
            nvcc_compilation_context,
            archs,
        )
        objects = [
            _compile_cuda_object(ctx, cuda_toolchain, compilation, src)
            for src in cu_srcs
        ]

    link_feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )
    link_deps = ctx.attr.deps + ctx.attr.implementation_deps + [ctx.attr._cudart]
    linking_context, linking_outputs = cc_common.create_linking_context_from_compilation_outputs(
        actions = ctx.actions,
        name = ctx.label.name,
        feature_configuration = link_feature_configuration,
        cc_toolchain = cc_toolchain,
        compilation_outputs = cc_common.create_compilation_outputs(
            pic_objects = depset(objects),
        ),
        linking_contexts = [dep[CcInfo].linking_context for dep in link_deps],
        user_link_flags = _expand_flags(
            ctx,
            "linkopts",
            ctx.attr.linkopts,
            targets = ctx.attr.additional_linker_inputs + ctx.attr.data,
        ),
        alwayslink = ctx.attr.alwayslink,
        additional_inputs = ctx.files.additional_linker_inputs,
        disallow_dynamic_library = ctx.attr.linkstatic,
    )

    output_files = []
    if linking_outputs.library_to_link:
        lib = linking_outputs.library_to_link
        for f in [lib.pic_static_library, lib.static_library, lib.dynamic_library, lib.interface_library]:
            if f:
                output_files.append(f)

    runfiles = ctx.runfiles(files = ctx.files.data).merge_all([
        dep[DefaultInfo].default_runfiles
        for dep in ctx.attr.data + ctx.attr.deps + ctx.attr.implementation_deps
    ])

    return [
        DefaultInfo(files = depset(output_files), runfiles = runfiles),
        CcInfo(
            compilation_context = public_compilation_context,
            linking_context = linking_context,
        ),
    ]

cuda_library = rule(
    implementation = _cuda_library_impl,
    attrs = {
        "srcs": attr.label_list(allow_files = [".cu", ".h", ".hh", ".hpp", ".hxx", ".cuh", ".inc", ".inl"]),
        "hdrs": attr.label_list(allow_files = True),
        "textual_hdrs": attr.label_list(allow_files = True),
        "deps": attr.label_list(providers = [CcInfo]),
        "implementation_deps": attr.label_list(providers = [CcInfo]),
        "data": attr.label_list(allow_files = True),
        "additional_compiler_inputs": attr.label_list(allow_files = True),
        "additional_linker_inputs": attr.label_list(allow_files = True),
        "includes": attr.string_list(),
        "defines": attr.string_list(),
        "local_defines": attr.string_list(),
        "include_prefix": attr.string(),
        "strip_include_prefix": attr.string(),
        "copts": attr.string_list(),
        "host_copts": attr.string_list(),
        "ptxasopts": attr.string_list(),
        "linkopts": attr.string_list(),
        "alwayslink": attr.bool(default = False),
        "linkstatic": attr.bool(default = True),
        "archs": attr.string_list(),
        "_default_archs": attr.label(
            default = Label("//bazel/cuda:archs"),
            providers = [BuildSettingInfo],
        ),
        "_copts": attr.label(
            default = Label("//bazel/cuda:copts"),
            providers = [BuildSettingInfo],
        ),
        "_cuda_headers": attr.label(
            default = Label("//bazel/cuda:headers"),
            providers = [CcInfo],
        ),
        "_cudart": attr.label(
            default = Label("//bazel/cuda:cudart_static"),
            providers = [CcInfo],
        ),
    },
    fragments = ["cpp"],
    provides = [CcInfo],
    toolchains = [_CUDA_TOOLCHAIN_TYPE] + use_cc_toolchain(),
)
