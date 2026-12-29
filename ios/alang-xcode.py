#!/usr/bin/env python3
"""Write an Xcode project for iOS apps written in alang.

    ios/alang-xcode.py [--project NAME] [--root DIR] [--team TEAM] [--check] OUT APP [OPTION...]...

APP is SOURCE.al, SOURCE.al:NAME, SOURCE.al:NAME:BUNDLE_ID or
SOURCE.al:NAME:BUNDLE_ID:local (NAME: the name of SOURCE with a capital
letter, life.al -> Life; BUNDLE_ID: org.alang.NAME in small letters;
either may be empty, notes.al:::local).  local lets the app talk to
servers of the local network without TLS (http://192.168.1.5:8080,
ws://name.local/...), as an app does whose server is on the developer's
machine: its Info.plist gets ios/app/Local.plist and a line that iOS
shows when it asks the user.

The options after an APP are for that app, those after an --extension
for that extension:

  --entitlements FILE  the entitlements it is signed with
                       (CODE_SIGN_ENTITLEMENTS): aps-environment for
                       remote notifications, the app groups and the
                       keychain access groups that an app shares with its
                       extensions, ...
  --plist FILE         keys for its Info.plist, beside those that Xcode
                       makes (INFOPLIST_FILE): UIBackgroundModes,
                       BGTaskSchedulerPermittedIdentifiers, ...  An app
                       with local has NSAppTransportSecurity with
                       NSAllowsLocalNetworking there itself (as
                       ios/app/Local.plist), and an extension NSExtension
                       (as ios/app/NotificationService.plist).
  --swift FILE         a Swift file of its own, in place of
                       ios/app/AlangApp.swift (of an extension:
                       ios/app/NotificationService.swift); once for each
                       file.
  --strings DIR        its languages: DIR has a folder for each (en.lproj,
                       ja.lproj, ...) with InfoPlist.strings, the texts of
                       its Info.plist in that language (what iOS asks the
                       person for it, NSCameraUsageDescription, and the
                       name below the icon, CFBundleDisplayName), and
                       other .strings files.  Each file becomes a
                       localized resource of the target, and the project
                       knows the languages.
  --assets DIR         an asset catalog of an app's own (DIR.xcassets), in
                       place of ios/app/Assets.xcassets, the icon of alang;
                       it has the app's icon as AppIcon (AppIcon.appiconset
                       with one picture of 1024 by 1024 pixels without
                       transparency), and the pictures that the app shows.
  --extension SOURCE.al[:NAME[:BUNDLE_ID]]
                       a notification service extension of the app, which
                       runs the program SOURCE.al without a screen before
                       a remote notification with mutable-content shows
                       (NAME: as for an app; BUNDLE_ID: the app's, a dot
                       and NAME in small letters).  The program is one of
                       its own: it imports what it shares with the app's,
                       and links with AlangCore of ios/AlangKit only,
                       without SwiftUI's views.

These files stay the app's: the project names them where they are, so
writing it again keeps them.  OUT gets NAME.xcodeproj (NAME of
--project, or of the first app) with one app target for each APP, a
target for each extension, and a shared scheme for each app.  A target:

  - compiles its program before the Swift sources (a Run Script phase that
    calls ios/alang-object.sh, which writes the object file for the
    simulator or for a device, as Xcode builds; the program is compiled in
    the directory of --root, where its imports are found: default OUT);
  - links the object file (OTHER_LDFLAGS) with the Swift package
    ios/AlangKit (an extension with its part AlangCore) and its Swift
    files;
  - is signed by Xcode (automatic signing) with the team of --team, or the
    one that is chosen in Xcode under Signing & Capabilities;
  - an app has the icon AppIcon of its asset catalog (ios/app/Assets.xcassets
    unless --assets): App Store Connect takes no app without an icon;
  - runs on iOS 18.0 and later, on iPhone and iPad.

An app embeds its extensions and builds them before itself.  The paths to
this repository are written relative to OUT when OUT is in it, else
whole; the paths to the programs and the files of the options relative to
OUT when they are in it.  The project has nothing of the machine it was
written on but those paths and the team.  examples/ios/Examples.xcodeproj
is written by this script (examples/ios/build.sh --project).  With
--check nothing is written: the status is 1 when the project there is
not what this script would write.
"""

import hashlib
import os
import plistlib
import subprocess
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
    add("XCLocalSwiftPackageReference", pkg, f'XCLocalSwiftPackageReference "{kit_rel}"',
        f"{{isa = XCLocalSwiftPackageReference; relativePath = {quote(kit_rel)}; }}")

    group_files = []  # the programs, then the other files
    other_files = []
    product_files = []
    targets = []
    swift_refs = {}  # path of a Swift file -> its reference
    regions = set()  # the languages of --strings

    def swift_ref(path):
        """The reference of a Swift file, one for each file: those of
        ios/app by their names, as the project had them first."""
        if path not in swift_refs:
            base = os.path.basename(path)
            mine = os.path.dirname(path) == os.path.join(ROOT, "ios", "app")
            ref = ident(name, base) if mine else ident(name, "swift", path_from(out, path))
            swift_refs[path] = ref
            add("PBXFileReference", ref, base,
                "{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; "
                f"name = {quote(base)}; path = {quote(path_from(out, path))}; sourceTree = SOURCE_ROOT; }}")
            other_files.append((ref, base))
        return swift_refs[path]

    def file_ref(path, kind):
        """The reference of an entitlements file or a property list."""
        ref = ident(name, "file", path_from(out, path))
        if all(r != ref for r, _ in other_files):
            base = os.path.basename(path)
            add("PBXFileReference", ref, base,
                f"{{isa = PBXFileReference; lastKnownFileType = {kind}; "
                f"name = {quote(base)}; path = {quote(path_from(out, path))}; sourceTree = SOURCE_ROOT; }}")
            other_files.append((ref, base))
        return ref

    def target(a, app, extension):
        """The target of the app a (with app = a) or of its extension a:
        its id and the build files of its program, its Swift files and
        its package; the settings of its configurations."""
        tname = a["name"]
        t = ident(name, tname, "target")
        src_rel = path_from(out, a["source"])
        al_ref = ident(name, tname, "source")
        if extension and a["source"] == app["source"]:
            al_ref = ident(name, app["name"], "source")
        product_ref = ident(name, tname, "product")
        kit_bf = ident(name, tname, "AlangKit in Frameworks")
        kit_dep = ident(name, tname, "AlangKit dependency")
        script_ph = ident(name, tname, "script")
        sources_ph = ident(name, tname, "sources")
        fw_ph = ident(name, tname, "frameworks")
        res_ph = ident(name, tname, "resources")
        configs = ident(name, tname, "configurations")
        debug = ident(name, tname, "Debug")
        release = ident(name, tname, "Release")
        obj = os.path.splitext(os.path.basename(a["source"]))[0] + ".o"
        kit = "AlangCore" if extension else "AlangKit"
        wrapper = ".appex" if extension else ".app"
        al_base = os.path.basename(a["source"])
        if all(r != al_ref for r, _ in group_files):
            group_files.append((al_ref, al_base))
            add("PBXFileReference", al_ref, al_base,
                "{isa = PBXFileReference; lastKnownFileType = text; "
                f"name = {quote(al_base)}; path = {quote(src_rel)}; sourceTree = SOURCE_ROOT; }}")
        product_files.append((product_ref, tname + wrapper))
        targets.append((t, tname, extension))

        if extension:
            add("PBXFileReference", product_ref, tname + wrapper,
                '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; '
                f"path = {quote(tname + wrapper)}; sourceTree = BUILT_PRODUCTS_DIR; }}")
        else:
            add("PBXFileReference", product_ref, tname + wrapper,
                "{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; "
                f"path = {quote(tname + wrapper)}; sourceTree = BUILT_PRODUCTS_DIR; }}")
        source_bfs = []
        for path in a["swift"]:
            ref = swift_ref(path)
            base = os.path.basename(path)
            mine = os.path.dirname(path) == os.path.join(ROOT, "ios", "app")
            bf = ident(name, tname, base + " in Sources") if mine else ident(name, tname, "swift", path_from(out, path))
            add("PBXBuildFile", bf, base + " in Sources",
                f"{{isa = PBXBuildFile; fileRef = {ref} /* {base} */; }}")
            source_bfs.append((bf, base))
        add("PBXBuildFile", kit_bf, f"{kit} in Frameworks",
            f"{{isa = PBXBuildFile; productRef = {kit_dep} /* {kit} */; }}")
        add("XCSwiftPackageProductDependency", kit_dep, kit,
            "{isa = XCSwiftPackageProductDependency; "
            f'package = {pkg} /* XCLocalSwiftPackageReference "{kit_rel}" */; productName = {kit}; }}')
        command = (f'exec "{srcroot(script)}" --root "{srcroot(root_rel)}" '
                   f'"{srcroot(src_rel)}" "$DERIVED_FILE_DIR/{obj}"\n')
        add("PBXShellScriptBuildPhase", script_ph, f"Compile {al_base}",
            "{isa = PBXShellScriptBuildPhase; alwaysOutOfDate = 1; buildActionMask = 2147483647; "
            "files = (); inputFileListPaths = (); inputPaths = (); "
            f"name = {quote('Compile ' + al_base)}; outputFileListPaths = (); "
            f"outputPaths = ({quote('$(DERIVED_FILE_DIR)/' + obj)}, ); runOnlyForDeploymentPostprocessing = 0; "
            f"shellPath = /bin/sh; shellScript = {quote(command)}; showEnvVarsInLog = 0; }}")
        files = "".join(f"{bf} /* {base} in Sources */, " for bf, base in source_bfs)
        add("PBXSourcesBuildPhase", sources_ph, "Sources",
            "{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; "
            f"files = ({files}); runOnlyForDeploymentPostprocessing = 0; }}")
        add("PBXFrameworksBuildPhase", fw_ph, "Frameworks",
            "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; "
            f"files = ({kit_bf} /* {kit} in Frameworks */, ); runOnlyForDeploymentPostprocessing = 0; }}")
        resources = ""
        for fname, langs in strings_of(a["strings"]):
            # a localized file: a variant group of a file for each language
            group = ident(name, tname, "strings", fname)
            kids = []
            for lang in langs:
                path = os.path.join(a["strings"], lang + ".lproj", fname)
                ref = ident(name, "file", path_from(out, path))
                add("PBXFileReference", ref, lang,
                    "{isa = PBXFileReference; lastKnownFileType = text.plist.strings; "
                    f"name = {quote(lang)}; path = {quote(path_from(out, path))}; sourceTree = SOURCE_ROOT; }}")
                kids.append(f"{ref} /* {lang} */, ")
                regions.add(lang)
            add("PBXVariantGroup", group, fname,
                f"{{isa = PBXVariantGroup; children = ({''.join(kids)}); name = {quote(fname)}; "
                'sourceTree = "<group>"; }')
            other_files.append((group, fname))
            bf = ident(name, tname, fname + " in Resources")
            add("PBXBuildFile", bf, fname + " in Resources",
                f"{{isa = PBXBuildFile; fileRef = {group} /* {fname} */; }}")
            resources += f"{bf} /* {fname} in Resources */, "
        if not extension:
            assets = a["assets"] or os.path.join(KIT, "app", "Assets.xcassets")
            assets_ref = file_ref(assets, "folder.assetcatalog")
            assets_base = os.path.basename(assets)
            assets_bf = ident(name, tname, "assets in Resources")
            add("PBXBuildFile", assets_bf, assets_base + " in Resources",
                f"{{isa = PBXBuildFile; fileRef = {assets_ref} /* {assets_base} */; }}")
            resources = f"{assets_bf} /* {assets_base} in Resources */, " + resources
        add("PBXResourcesBuildPhase", res_ph, "Resources",
            "{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; "
            f"files = ({resources}); runOnlyForDeploymentPostprocessing = 0; }}")
        phases = [(script_ph, "Compile"), (sources_ph, "Sources"), (fw_ph, "Frameworks"), (res_ph, "Resources")]
        deps = []
        if not extension and a["extensions"]:
            embed_ph = ident(name, tname, "embed extensions")
            embeds = []
            for e in a["extensions"]:
                ename = e["name"]
                e_t = ident(name, ename, "target")
                e_product = ident(name, ename, "product")
                bf = ident(name, tname, ename + ".appex in Embed Foundation Extensions")
                add("PBXBuildFile", bf, ename + ".appex in Embed Foundation Extensions",
                    f"{{isa = PBXBuildFile; fileRef = {e_product} /* {ename}.appex */; "
                    "settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; }")
                embeds.append((bf, ename))
                proxy = ident(name, tname, ename, "proxy")
                dep = ident(name, tname, ename, "dependency")
                add("PBXContainerItemProxy", proxy, "PBXContainerItemProxy",
                    f"{{isa = PBXContainerItemProxy; containerPortal = {proj} /* Project object */; "
                    f"proxyType = 1; remoteGlobalIDString = {e_t}; remoteInfo = {quote(ename)}; }}")
                add("PBXTargetDependency", dep, "PBXTargetDependency",
                    f"{{isa = PBXTargetDependency; target = {e_t} /* {ename} */; "
                    f"targetProxy = {proxy} /* PBXContainerItemProxy */; }}")
                deps.append(dep)
            files = "".join(f"{bf} /* {n}.appex in Embed Foundation Extensions */, " for bf, n in embeds)
            add("PBXCopyFilesBuildPhase", embed_ph, "Embed Foundation Extensions",
                '{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; '
                f'dstSubfolderSpec = 13; files = ({files}); name = "Embed Foundation Extensions"; '
                "runOnlyForDeploymentPostprocessing = 0; }")
            phases.append((embed_ph, "Embed Foundation Extensions"))
        plist = "".join(f"{i} /* {c} */, " for i, c in phases)
        dlist = "".join(f"{d} /* PBXTargetDependency */, " for d in deps)
        ptype = "com.apple.product-type.app-extension" if extension else "com.apple.product-type.application"
        add("PBXNativeTarget", t, tname,
            f"{{isa = PBXNativeTarget; buildConfigurationList = {configs} /* Build configuration list for PBXNativeTarget \"{tname}\" */; "
            f"buildPhases = ({plist}); "
            f"buildRules = (); dependencies = ({dlist}); name = {quote(tname)}; "
            f"packageProductDependencies = ({kit_dep} /* {kit} */, ); productName = {quote(tname)}; "
            f"productReference = {product_ref} /* {tname}{wrapper} */; productType = \"{ptype}\"; }}")
        common = {
            "CODE_SIGN_STYLE": "Automatic",
            "CURRENT_PROJECT_VERSION": "1",
            "DEVELOPMENT_TEAM": team,
            "GENERATE_INFOPLIST_FILE": "YES",
            "INFOPLIST_KEY_CFBundleDisplayName": tname,
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
            "MARKETING_VERSION": "1.0",
            "OTHER_LDFLAGS": ["$(inherited)", "$(DERIVED_FILE_DIR)/" + obj],
            "PRODUCT_BUNDLE_IDENTIFIER": a["bundle"],
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "SWIFT_EMIT_LOC_STRINGS": "NO",
            "TARGETED_DEVICE_FAMILY": "1,2",
        }
        if not extension and a["extensions"]:
            # an extension is signed already: it is copied in as it is
            common["COPY_PHASE_STRIP"] = "NO"
        if extension:
            common["LD_RUNPATH_SEARCH_PATHS"] = [
                "$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"]
            common["SKIP_INSTALL"] = "YES"
            common["INFOPLIST_FILE"] = path_from(out, a["plist"] or os.path.join(ROOT, "ios", "app", "NotificationService.plist"))
        else:
            common["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
            common["INFOPLIST_KEY_UIApplicationSceneManifest_Generation"] = "YES"
            common["INFOPLIST_KEY_UILaunchScreen_Generation"] = "YES"
            common["INFOPLIST_KEY_UISupportedInterfaceOrientations"] = "UIInterfaceOrientationPortrait"
            common["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad"] = (
                "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown "
                "UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight")
            if a["plist"]:
                # the keys of this file go into the Info.plist with those
                # that Xcode makes
                common["INFOPLIST_FILE"] = path_from(out, a["plist"])
            elif a["local"]:
                common["INFOPLIST_FILE"] = path_from(out, os.path.join(ROOT, "ios", "app", "Local.plist"))
            if a["local"]:
                common["INFOPLIST_KEY_NSLocalNetworkUsageDescription"] = f"{tname} talks to a server on your network."
        if a["plist"]:
            file_ref(a["plist"], "text.plist.xml")
        if a["entitlements"]:
            common["CODE_SIGN_ENTITLEMENTS"] = path_from(out, a["entitlements"])
            file_ref(a["entitlements"], "text.plist.entitlements")
        for cid, cname in ((debug, "Debug"), (release, "Release")):
            add("XCBuildConfiguration", cid, cname,
                "{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n"
                + settings(common, "\t\t\t\t")
                + f"\t\t\t}};\n\t\t\tname = {cname};\n\t\t}}")
        add("XCConfigurationList", configs, f'Build configuration list for PBXNativeTarget "{tname}"',
            f"{{isa = XCConfigurationList; buildConfigurations = ({debug} /* Debug */, {release} /* Release */, ); "
            "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }")

    for a in apps:
        target(a, a, False)
        for e in a["extensions"]:
            target(e, a, True)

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

    children = "".join(f"{i} /* {c} */, " for i, c in group_files + other_files)
    add("PBXGroup", main_group, "",
        f"{{isa = PBXGroup; children = ({children}{products} /* Products */, ); "
        'sourceTree = "<group>"; }')
    pchildren = "".join(f"{i} /* {c} */, " for i, c in product_files)
    add("PBXGroup", products, "Products",
        f'{{isa = PBXGroup; children = ({pchildren}); name = Products; sourceTree = "<group>"; }}')
    attrs = "".join(f"{t} = {{CreatedOnToolsVersion = 16.0; }}; " for t, _, _ in targets)
    tlist = "".join(f"{t} /* {a} */, " for t, a, _ in targets)
    add("PBXProject", proj, "Project object",
        "{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; "
        f"LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600; TargetAttributes = {{{attrs}}}; }}; "
        f'buildConfigurationList = {plist} /* Build configuration list for PBXProject "{name}" */; '
        "developmentRegion = en; hasScannedForEncodings = 0; "
        f"knownRegions = ({''.join(quote(r) + ', ' for r in ['en', 'Base'] + sorted(regions - {'en', 'Base'}))}); "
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
    return text, [(t, a) for t, a, ext in targets if not ext]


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


def strings_of(folder):
    """The files of the languages of the folder of --strings: (name of a
    .strings file, the languages that have it), in order; none for ""."""
    if not folder:
        return []
    files = {}
    for d in sorted(os.listdir(folder)):
        if d.endswith(".lproj") and os.path.isdir(os.path.join(folder, d)):
            for f in sorted(os.listdir(os.path.join(folder, d))):
                if f.endswith(".strings"):
                    files.setdefault(f, []).append(d[:-len(".lproj")])
    return sorted(files.items())


def fail(text):
    sys.exit(f"alang-xcode.py: {text}")


def plist_keys(path):
    """The keys of the property list at path."""
    try:
        with open(path, "rb") as f:
            d = plistlib.load(f)
    except (OSError, plistlib.InvalidFileException, ValueError) as e:
        fail(f"{path} is no property list: {e}")
    if not isinstance(d, dict):
        fail(f"{path} is no dictionary")
    return d


def check_name(name):
    if not name or not all(c.isalnum() or c in "_-" for c in name):
        fail(f"a name has letters, digits, - and _: {name}")


def main(argv):
    name = ""
    root = ""
    team = ""
    check = False
    out = None
    apps = []
    last = None  # the app or extension the options are for
    i = 0

    def value():
        if i + 1 >= len(argv):
            fail(f"{argv[i]} needs a value\n{__doc__}")
        return argv[i + 1]

    def program(path):
        source = os.path.abspath(path)
        if not os.path.isfile(source):
            fail(f"no such program: {path}")
        return source

    def capital(source):
        base = os.path.splitext(os.path.basename(source))[0]
        return base[:1].upper() + base[1:]

    while i < len(argv):
        a = argv[i]
        if a in ("--project", "--root", "--team"):
            v = value()
            if a == "--project":
                name = v
            elif a == "--root":
                root = v
            else:
                team = v
            i += 2
            continue
        if a == "--check":
            check = True
            i += 1
            continue
        if a == "--assets":
            if not any(last is x for x in apps):
                fail("--assets comes after the app it is for")
            path = os.path.abspath(value())
            if not os.path.isfile(os.path.join(path, "AppIcon.appiconset", "Contents.json")):
                fail(f"{argv[i + 1]} is no asset catalog with an icon AppIcon (AppIcon.appiconset)")
            last["assets"] = path
            i += 2
            continue
        if a == "--strings":
            if last is None:
                fail("--strings comes after the app or the extension it is for")
            path = os.path.abspath(value())
            if not os.path.isdir(path):
                fail(f"no such folder: {argv[i + 1]}")
            if not strings_of(path):
                fail(f"{argv[i + 1]} has no folder NAME.lproj with a .strings file")
            for fname, langs in strings_of(path):
                for lang in langs:
                    f = os.path.join(path, lang + ".lproj", fname)
                    if subprocess.run(["plutil", "-lint", "-s", f]).returncode != 0:
                        fail(f"{f} is no strings file")
            last["strings"] = path
            i += 2
            continue
        if a in ("--entitlements", "--plist", "--swift"):
            if last is None:
                fail(f"{a} comes after the app or the extension it is for")
            path = os.path.abspath(value())
            if not os.path.isfile(path):
                fail(f"no such file: {argv[i + 1]}")
            if a == "--swift":
                if not last["own_swift"]:
                    last["swift"] = []
                    last["own_swift"] = True
                last["swift"].append(path)
            else:
                last[a[2:]] = path
            i += 2
            continue
        if a == "--extension":
            if not apps:
                fail("--extension comes after the app it is for")
            app = apps[-1]
            parts = value().split(":")
            if len(parts) > 3:
                fail(f"an extension is SOURCE.al[:NAME[:BUNDLE_ID]]: {argv[i + 1]}")
            source = program(parts[0])
            ename = parts[1] if len(parts) > 1 and parts[1] else capital(source)
            check_name(ename)
            bundle = parts[2] if len(parts) > 2 and parts[2] else app["bundle"] + "." + "".join(
                c if c.isalnum() or c == "-" else "-" for c in ename.lower())
            if not bundle.startswith(app["bundle"] + "."):
                fail(f"the bundle ID of an extension begins with the app's and a dot: {bundle}")
            last = {"source": source, "name": ename, "bundle": bundle, "local": False,
                    "swift": [os.path.join(KIT, "app", "NotificationService.swift")], "own_swift": False,
                    "entitlements": "", "plist": "", "assets": "", "strings": "", "extensions": []}
            app["extensions"].append(last)
            i += 2
            continue
        if a.startswith("-"):
            fail(f"unknown option {a}\n{__doc__}")
        if out is None:
            out = os.path.abspath(a)
            i += 1
            continue
        parts = a.split(":")
        source = program(parts[0])
        app = parts[1] if len(parts) > 1 and parts[1] else capital(source)
        check_name(app)
        bundle = parts[2] if len(parts) > 2 and parts[2] else "org.alang." + "".join(
            c if c.isalnum() or c in ".-" else "-" for c in app.lower())
        if len(parts) > 3 and parts[3] not in ("", "local"):
            fail(f"after the bundle ID comes local or nothing: {a}")
        last = {"source": source, "name": app, "bundle": bundle,
                "local": len(parts) > 3 and parts[3] == "local",
                "swift": [os.path.join(KIT, "app", "AlangApp.swift")], "own_swift": False,
                "entitlements": "", "plist": "", "assets": "", "strings": "", "extensions": []}
        apps.append(last)
        i += 1
    if out is None or not apps:
        sys.exit(__doc__)
    names = [a["name"] for a in apps] + [e["name"] for a in apps for e in a["extensions"]]
    for n in names:
        if names.count(n) > 1:
            fail(f"two targets have the name {n}")
    for a in apps:
        if a["plist"] and a["local"]:
            ats = plist_keys(a["plist"]).get("NSAppTransportSecurity", {})
            if not isinstance(ats, dict) or ats.get("NSAllowsLocalNetworking") is not True:
                fail(f"{a['plist']}: an app with local and keys of its own has "
                     "NSAppTransportSecurity with NSAllowsLocalNetworking there (as ios/app/Local.plist)")
        for e in a["extensions"]:
            if e["plist"] and "NSExtension" not in plist_keys(e["plist"]):
                fail(f"{e['plist']}: the keys of an extension have NSExtension "
                     "(as ios/app/NotificationService.plist)")
    root = os.path.abspath(root or out)
    name = name or apps[0]["name"]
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
                fail(f"{path} is not what it would write")
        return
    os.makedirs(schemes, exist_ok=True)
    for path, want in files:
        with open(path, "w") as f:
            f.write(want)
    print(proj_dir)


if __name__ == "__main__":
    main(sys.argv[1:])
