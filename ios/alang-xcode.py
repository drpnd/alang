#!/usr/bin/env python3
"""Write an Xcode project for iOS apps written in alang.

    ios/alang-xcode.py [--project NAME] [--root DIR] [--team TEAM] [--check] OUT APP...

APP is SOURCE.al, SOURCE.al:NAME, SOURCE.al:NAME:BUNDLE_ID or
SOURCE.al:NAME:BUNDLE_ID:local (NAME: the name of SOURCE with a capital
letter, life.al -> Life; BUNDLE_ID: org.alang.NAME in small letters;
either may be empty, notes.al:::local).  local lets the app talk to
servers of the local network without TLS (http://192.168.1.5:8080,
ws://name.local/...), as an app does whose server is on the developer's
machine: its Info.plist gets ios/app/Local.plist and a line that iOS
shows when it asks the user.  OUT gets NAME.xcodeproj (NAME of
--project, or of the first app) with one app target for each APP and a
shared scheme for each.  A target:

  - compiles its program before the Swift sources (a Run Script phase that
    calls ios/alang-object.sh, which writes the object file for the
    simulator or for a device, as Xcode builds; the program is compiled in
    the directory of --root, where its imports are found: default OUT);
  - links the object file (OTHER_LDFLAGS) with the Swift package
    ios/AlangKit and ios/app/AlangApp.swift;
  - is signed by Xcode (automatic signing) with the team of --team, or the
    one that is chosen in Xcode under Signing & Capabilities;
  - runs on iOS 18.0 and later, on iPhone and iPad.

The paths to this repository are written relative to OUT when OUT is in
it, else whole; the paths to the programs relative to OUT when they are in
it.  The project has nothing of the machine it was written on
but those paths and the team.  examples/ios/Examples.xcodeproj is written
by this script (examples/ios/build.sh --project).  With --check nothing
is written: the status is 1 when the project there is not what this
script would write.
"""

import hashlib
import os
import sys

KIT = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(KIT)


def ident(*words):
    """A fixed id of 24 hex digits for the object of these words."""
    return hashlib.md5("/".join(words).encode()).hexdigest()[:24].upper()


def quote(s):
    """s as a value of a project file."""
    if s and all(c.isalnum() or c in "._/$" for c in s) and "__" not in s:
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def path_from(out, target):
    """target as Xcode finds it from the project directory out: relative
    when it is in out, or when both are in this repository."""
    out = os.path.abspath(out)
    target = os.path.abspath(target)

    def inside(p, d):
        return os.path.commonpath([p, d]) == d

    if inside(target, out) or (inside(out, ROOT) and inside(target, ROOT)):
        return os.path.relpath(target, out)
    return target


def settings(d, indent):
    lines = []
    for k in sorted(d):
        v = d[k]
        if isinstance(v, list):
            items = "".join(f"{indent}\t{quote(x)},\n" for x in v)
            lines.append(f"{indent}{quote(k)} = (\n{items}{indent});\n")
        else:
            lines.append(f"{indent}{quote(k)} = {quote(v)};\n")
    return "".join(lines)


def project(name, out, root, team, apps):
    kit_rel = path_from(out, os.path.join(ROOT, "ios", "AlangKit"))
    app_swift = path_from(out, os.path.join(ROOT, "ios", "app", "AlangApp.swift"))
    script = path_from(out, os.path.join(ROOT, "ios", "alang-object.sh"))
    root_rel = path_from(out, root)

    def srcroot(p):
        return p if os.path.isabs(p) else "$SRCROOT/" + p

    o = {}  # section -> list of (id, comment, body)

    def add(section, oid, comment, body):
        o.setdefault(section, []).append((oid, comment, body))

    proj = ident(name, "project")
    main_group = ident(name, "main group")
    products = ident(name, "products")
    pkg = ident(name, "package AlangKit")
    swift_ref = ident(name, "AlangApp.swift")
    add("PBXFileReference", swift_ref, "AlangApp.swift",
        "{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = AlangApp.swift; "
        f"path = {quote(app_swift)}; sourceTree = SOURCE_ROOT; }}")
    add("XCLocalSwiftPackageReference", pkg, f'XCLocalSwiftPackageReference "{kit_rel}"',
        f"{{isa = XCLocalSwiftPackageReference; relativePath = {quote(kit_rel)}; }}")

    group_files = []
    product_files = []
    targets = []
    local_plist = path_from(out, os.path.join(ROOT, "ios", "app", "Local.plist"))
    for source, app, bundle, local in apps:
        t = ident(name, app, "target")
        src_rel = path_from(out, source)
        al_ref = ident(name, app, "source")
        app_ref = ident(name, app, "product")
        swift_bf = ident(name, app, "AlangApp.swift in Sources")
        kit_bf = ident(name, app, "AlangKit in Frameworks")
        kit_dep = ident(name, app, "AlangKit dependency")
        script_ph = ident(name, app, "script")
        sources_ph = ident(name, app, "sources")
        fw_ph = ident(name, app, "frameworks")
        res_ph = ident(name, app, "resources")
        configs = ident(name, app, "configurations")
        debug = ident(name, app, "Debug")
        release = ident(name, app, "Release")
        obj = os.path.splitext(os.path.basename(source))[0] + ".o"
        group_files.append((al_ref, os.path.basename(source)))
        product_files.append((app_ref, app + ".app"))
        targets.append((t, app))

        add("PBXFileReference", al_ref, os.path.basename(source),
            "{isa = PBXFileReference; lastKnownFileType = text; "
            f"name = {quote(os.path.basename(source))}; path = {quote(src_rel)}; sourceTree = SOURCE_ROOT; }}")
        add("PBXFileReference", app_ref, app + ".app",
            "{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; "
            f"path = {quote(app + '.app')}; sourceTree = BUILT_PRODUCTS_DIR; }}")
        add("PBXBuildFile", swift_bf, "AlangApp.swift in Sources",
            f"{{isa = PBXBuildFile; fileRef = {swift_ref} /* AlangApp.swift */; }}")
        add("PBXBuildFile", kit_bf, "AlangKit in Frameworks",
            f"{{isa = PBXBuildFile; productRef = {kit_dep} /* AlangKit */; }}")
        add("XCSwiftPackageProductDependency", kit_dep, "AlangKit",
            "{isa = XCSwiftPackageProductDependency; "
            f'package = {pkg} /* XCLocalSwiftPackageReference "{kit_rel}" */; productName = AlangKit; }}')
        command = (f'exec "{srcroot(script)}" --root "{srcroot(root_rel)}" '
                   f'"{srcroot(src_rel)}" "$DERIVED_FILE_DIR/{obj}"\n')
        add("PBXShellScriptBuildPhase", script_ph, f"Compile {os.path.basename(source)}",
            "{isa = PBXShellScriptBuildPhase; alwaysOutOfDate = 1; buildActionMask = 2147483647; "
            "files = (); inputFileListPaths = (); inputPaths = (); "
            f"name = {quote('Compile ' + os.path.basename(source))}; outputFileListPaths = (); "
            f"outputPaths = ({quote('$(DERIVED_FILE_DIR)/' + obj)}, ); runOnlyForDeploymentPostprocessing = 0; "
            f"shellPath = /bin/sh; shellScript = {quote(command)}; showEnvVarsInLog = 0; }}")
        add("PBXSourcesBuildPhase", sources_ph, "Sources",
            "{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; "
            f"files = ({swift_bf} /* AlangApp.swift in Sources */, ); runOnlyForDeploymentPostprocessing = 0; }}")
        add("PBXFrameworksBuildPhase", fw_ph, "Frameworks",
            "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; "
            f"files = ({kit_bf} /* AlangKit in Frameworks */, ); runOnlyForDeploymentPostprocessing = 0; }}")
        add("PBXResourcesBuildPhase", res_ph, "Resources",
            "{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); "
            "runOnlyForDeploymentPostprocessing = 0; }")
        add("PBXNativeTarget", t, app,
            f"{{isa = PBXNativeTarget; buildConfigurationList = {configs} /* Build configuration list for PBXNativeTarget \"{app}\" */; "
            f"buildPhases = ({script_ph} /* Compile */, {sources_ph} /* Sources */, {fw_ph} /* Frameworks */, {res_ph} /* Resources */, ); "
            f"buildRules = (); dependencies = (); name = {quote(app)}; "
            f"packageProductDependencies = ({kit_dep} /* AlangKit */, ); productName = {quote(app)}; "
            f"productReference = {app_ref} /* {app}.app */; productType = \"com.apple.product-type.application\"; }}")
        common = {
            "CODE_SIGN_STYLE": "Automatic",
            "CURRENT_PROJECT_VERSION": "1",
            "DEVELOPMENT_TEAM": team,
            "GENERATE_INFOPLIST_FILE": "YES",
            "INFOPLIST_KEY_CFBundleDisplayName": app,
            "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
            "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
            "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait",
            "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":
                "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown "
                "UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
            "MARKETING_VERSION": "1.0",
            "OTHER_LDFLAGS": ["$(inherited)", "$(DERIVED_FILE_DIR)/" + obj],
            "PRODUCT_BUNDLE_IDENTIFIER": bundle,
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "SWIFT_EMIT_LOC_STRINGS": "NO",
            "TARGETED_DEVICE_FAMILY": "1,2",
        }
        if local:
            # the keys of this file go into the Info.plist with those
            # that Xcode makes
            common["INFOPLIST_FILE"] = local_plist
            common["INFOPLIST_KEY_NSLocalNetworkUsageDescription"] = f"{app} talks to a server on your network."
        for cid, cname in ((debug, "Debug"), (release, "Release")):
            add("XCBuildConfiguration", cid, cname,
                "{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n"
                + settings(common, "\t\t\t\t")
                + f"\t\t\t}};\n\t\t\tname = {cname};\n\t\t}}")
        add("XCConfigurationList", configs, f'Build configuration list for PBXNativeTarget "{app}"',
            f"{{isa = XCConfigurationList; buildConfigurations = ({debug} /* Debug */, {release} /* Release */, ); "
            "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }")

    base = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
        "GCC_NO_COMMON_BLOCKS": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "18.0",
        "SDKROOT": "iphoneos",
        "SWIFT_VERSION": "5.0",
    }
    pdebug = dict(base, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    })
    prelease = dict(base, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O",
        "VALIDATE_PRODUCT": "YES",
    })
    plist = ident(name, "project configurations")
    for cname, s in (("Debug", pdebug), ("Release", prelease)):
        add("XCBuildConfiguration", ident(name, "project", cname), cname,
            "{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n"
            + settings(s, "\t\t\t\t")
            + f"\t\t\t}};\n\t\t\tname = {cname};\n\t\t}}")
    add("XCConfigurationList", plist, f'Build configuration list for PBXProject "{name}"',
        f"{{isa = XCConfigurationList; buildConfigurations = ({ident(name, 'project', 'Debug')} /* Debug */, "
        f"{ident(name, 'project', 'Release')} /* Release */, ); defaultConfigurationIsVisible = 0; "
        "defaultConfigurationName = Release; }")

    children = "".join(f"{i} /* {c} */, " for i, c in group_files)
    add("PBXGroup", main_group, "",
        f"{{isa = PBXGroup; children = ({children}{swift_ref} /* AlangApp.swift */, {products} /* Products */, ); "
        'sourceTree = "<group>"; }')
    pchildren = "".join(f"{i} /* {c} */, " for i, c in product_files)
    add("PBXGroup", products, "Products",
        f'{{isa = PBXGroup; children = ({pchildren}); name = Products; sourceTree = "<group>"; }}')
    attrs = "".join(f"{t} = {{CreatedOnToolsVersion = 16.0; }}; " for t, _ in targets)
    tlist = "".join(f"{t} /* {a} */, " for t, a in targets)
    add("PBXProject", proj, "Project object",
        "{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; "
        f"LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600; TargetAttributes = {{{attrs}}}; }}; "
        f'buildConfigurationList = {plist} /* Build configuration list for PBXProject "{name}" */; '
        "developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, ); "
        f"mainGroup = {main_group}; minimizedProjectReferenceProxies = 1; "
        f'packageReferences = ({pkg} /* XCLocalSwiftPackageReference "{kit_rel}" */, ); '
        f"preferredProjectObjectVersion = 60; productRefGroup = {products} /* Products */; "
        f'projectDirPath = ""; projectRoot = ""; targets = ({tlist}); }}')

    text = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
    for section in sorted(o):
        text += f"\n/* Begin {section} section */\n"
        for oid, comment, body in sorted(o[section]):
            c = f" /* {comment} */" if comment else ""
            text += f"\t\t{oid}{c} = {body};\n"
        text += f"/* End {section} section */\n"
    text += f"\t}};\n\trootObject = {proj} /* Project object */;\n}}\n"
    return text, targets


def scheme(project_name, target, app):
    ref = (f'            <BuildableReference\n'
           f'               BuildableIdentifier = "primary"\n'
           f'               BlueprintIdentifier = "{target}"\n'
           f'               BuildableName = "{app}.app"\n'
           f'               BlueprintName = "{app}"\n'
           f'               ReferencedContainer = "container:{project_name}.xcodeproj">\n'
           f'            </BuildableReference>\n')
    runnable = ('      <BuildableProductRunnable\n         runnableDebuggingMode = "0">\n'
                + ref.replace("            ", "         ") + '      </BuildableProductRunnable>\n')
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<Scheme\n   LastUpgradeVersion = "1600"\n'
            '   version = "1.7">\n   <BuildAction\n      parallelizeBuildables = "YES"\n'
            '      buildImplicitDependencies = "YES">\n      <BuildActionEntries>\n'
            '         <BuildActionEntry\n            buildForTesting = "YES"\n'
            '            buildForRunning = "YES"\n            buildForProfiling = "YES"\n'
            '            buildForArchiving = "YES"\n            buildForAnalyzing = "YES">\n'
            + ref.replace("            ", "            ") +
            '         </BuildActionEntry>\n      </BuildActionEntries>\n   </BuildAction>\n'
            '   <TestAction\n      buildConfiguration = "Debug"\n'
            '      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"\n'
            '      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"\n'
            '      shouldUseLaunchSchemeArgsEnv = "YES">\n   </TestAction>\n'
            '   <LaunchAction\n      buildConfiguration = "Debug"\n'
            '      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"\n'
            '      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"\n'
            '      launchStyle = "0"\n      useCustomWorkingDirectory = "NO"\n'
            '      ignoresPersistentStateOnLaunch = "NO"\n      debugDocumentVersioning = "YES"\n'
            '      debugServiceExtension = "internal"\n      allowLocationSimulation = "YES">\n'
            + runnable +
            '   </LaunchAction>\n   <ProfileAction\n      buildConfiguration = "Release"\n'
            '      shouldUseLaunchSchemeArgsEnv = "YES"\n      savedToolIdentifier = ""\n'
            '      useCustomWorkingDirectory = "NO"\n      debugDocumentVersioning = "YES">\n'
            + runnable +
            '   </ProfileAction>\n   <AnalyzeAction\n      buildConfiguration = "Debug">\n'
            '   </AnalyzeAction>\n   <ArchiveAction\n      buildConfiguration = "Release"\n'
            '      revealArchiveInOrganizer = "YES">\n   </ArchiveAction>\n</Scheme>\n')


def main(argv):
    name = ""
    root = ""
    team = ""
    check = False
    rest = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--project", "--root", "--team") and i + 1 < len(argv):
            if a == "--project":
                name = argv[i + 1]
            elif a == "--root":
                root = argv[i + 1]
            else:
                team = argv[i + 1]
            i += 2
            continue
        if a == "--check":
            check = True
            i += 1
            continue
        if a.startswith("-"):
            sys.exit(f"alang-xcode.py: unknown option {a}\n{__doc__}")
        rest.append(a)
        i += 1
    if len(rest) < 2:
        sys.exit(__doc__)
    out = os.path.abspath(rest[0])
    root = os.path.abspath(root or out)
    apps = []
    for spec in rest[1:]:
        parts = spec.split(":")
        source = os.path.abspath(parts[0])
        if not os.path.isfile(source):
            sys.exit(f"alang-xcode.py: no such program: {parts[0]}")
        base = os.path.splitext(os.path.basename(source))[0]
        app = parts[1] if len(parts) > 1 and parts[1] else base[:1].upper() + base[1:]
        if not all(c.isalnum() or c in "_-" for c in app):
            sys.exit(f"alang-xcode.py: an app name has letters, digits, - and _: {app}")
        bundle = parts[2] if len(parts) > 2 and parts[2] else "org.alang." + "".join(
            c if c.isalnum() or c in ".-" else "-" for c in app.lower())
        if len(parts) > 3 and parts[3] not in ("", "local"):
            sys.exit(f"alang-xcode.py: after the bundle ID comes local or nothing: {spec}")
        apps.append((source, app, bundle, len(parts) > 3 and parts[3] == "local"))
    name = name or apps[0][1]
    text, targets = project(name, out, root, team, apps)
    proj_dir = os.path.join(out, name + ".xcodeproj")
    schemes = os.path.join(proj_dir, "xcshareddata", "xcschemes")
    files = [(os.path.join(proj_dir, "project.pbxproj"), text)]
    for t, app in targets:
        files.append((os.path.join(schemes, app + ".xcscheme"), scheme(name, t, app)))
    if check:
        for path, want in files:
            try:
                with open(path) as f:
                    same = f.read() == want
            except OSError:
                same = False
            if not same:
                sys.exit(f"alang-xcode.py: {path} is not what it would write")
        return
    os.makedirs(schemes, exist_ok=True)
    for path, want in files:
        with open(path, "w") as f:
            f.write(want)
    print(proj_dir)


if __name__ == "__main__":
    main(sys.argv[1:])
