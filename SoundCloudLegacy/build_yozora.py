#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Stage and build the armv7 soundwisp variant of the pinned upstream tree."""

import argparse
import json
from pathlib import Path
import platform
import re
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent
UPSTREAM = "https://github.com/sqmrak/yozora.git"
REVISION = "825c5c38d7e7fb757572d46473cc55f898388f32"
STAGE = ROOT / "build" / "yozora"
VERSION = "1.2.0"
PRERELEASE = ""
VERSION_PARTS = tuple(int(part) for part in VERSION.split("."))
VERSION_PREFIX = "v." if VERSION_PARTS[0] >= 1 or (VERSION_PARTS[:2] == (0, 5) and VERSION_PARTS >= (0, 5, 10)) else ""
RELEASE = f"{VERSION_PREFIX}{VERSION}" + (f"-{PRERELEASE}" if PRERELEASE else "")
IPA = f"soundwisp-{RELEASE}-armv7.ipa"
APP_SOURCES = tuple(sorted((ROOT / "App").glob("Oblako*.[hmc]")))
LOCALIZATIONS = ("en", "ru")


def run(*args, cwd=None, capture=False):
    return subprocess.run(args, cwd=cwd, check=True, capture_output=capture).stdout


def pinned_file(name):
    return run("git", "show", f"{REVISION}:{name}", cwd=STAGE, capture=True)


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Unexpected upstream layout for {old!r}")
    return text.replace(old, new, 1)


def write(name, data):
    path = STAGE / name
    if isinstance(data, str):
        data = data.encode("utf-8")
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def prepare(source, built_core=None):
    if not STAGE.exists():
        STAGE.parent.mkdir(parents=True, exist_ok=True)
        run("git", "init", "-q", str(STAGE))
    if not (STAGE / ".git").is_dir():
        raise ValueError(f"Expected a staging Git directory at {STAGE}")

    if not (STAGE / "meow.toml").exists():
        run("git", "fetch", "--depth=1", source, REVISION, cwd=STAGE)
        run("git", "checkout", "--detach", REVISION, cwd=STAGE)
    head = run("git", "rev-parse", "HEAD", cwd=STAGE, capture=True).decode().strip()
    if head != REVISION:
        raise ValueError(f"Expected Yozora {REVISION} in {STAGE}; got {head}")

    core_header = pinned_file("core/core/yozora_core.h").decode()
    core_header = replace_once(core_header, 'void yozora_core_destroy(yozora_core *core);',
        'void yozora_core_configure_soundwisp(yozora_core *core, int catalog, int mediaSource);\n'
        'void yozora_core_destroy(yozora_core *core);')
    write("core/core/yozora_core.h", core_header)
    core_source = pinned_file("core/core/yozora_core.cpp").decode()
    core_source = replace_once(core_source, 'extern "C" void yozora_core_set_roots(const char* roots)',
        '''// Configure the page before its first navigation. Keep track search text-only.
extern "C" void yozora_core_configure_soundwisp(yozora_core* core, int catalog, int mediaSource)
{
    if (!core)
        return;
    YozoraCoreThread::post([core, catalog, mediaSource] {
        auto& settings = core->page->settings();
        settings.setLoadsImagesAutomatically(false);
        settings.setLinkPrefetchEnabled(false);
        settings.setMediaSourceEnabled(mediaSource != 0);
#if ENABLE(WEB_AUDIO)
        settings.setWebAudioEnabled(false);
#endif
        if (!catalog) {
            // The user selected this one track in the native UI. There is no browser view to tap.
            settings.setRequiresUserGestureForAudioPlayback(false);
            settings.setMediaDataLoadsAutomatically(true);
        }
    });
}

extern "C" void yozora_core_set_roots(const char* roots)''')
    write("core/core/yozora_core.cpp", core_source)
    proxy = pinned_file("core/yozora_stream_proxy.c").decode()
    proxy = replace_once(proxy, '#include "yozora_stream_proxy.h"',
        '''#include "yozora_stream_proxy.h"
#if defined(__APPLE__)
extern void oblako_stream_transfer(const char *host, int kind, long httpStatus, int code, long tlsResult) __attribute__((weak_import));
#endif''')
    proxy = replace_once(proxy, '    return curl_easy_perform(easy);',
        '''    CURLcode code = curl_easy_perform(easy);
#if defined(__APPLE__)
    int playlist = !t->collect && t->mode == MODE_BUFFER;
    if (oblako_stream_transfer) {
        long tls = 0;
        curl_easy_getinfo(easy, CURLINFO_SSL_VERIFYRESULT, &tls);
        const char *server = host_of(url, host, sizeof host, &https) ? host : NULL;
        oblako_stream_transfer(server, playlist, t->status, code, tls);
    }
#endif
    return code;''')
    proxy = replace_once(proxy, '    if (status != YOZORA_FMP4_OK || !ts_size) {',
        '''    if (status != YOZORA_FMP4_OK || !ts_size) {
#if defined(__APPLE__)
        if (oblako_stream_transfer)
            oblako_stream_transfer(copy->host, 2, 502, (int)status, 0);
#endif''')
    proxy = replace_once(proxy,
        'extern void oblako_stream_transfer(const char *host,',
        'extern char *oblako_select_hls_variant(const char *, size_t, int, size_t *) __attribute__((weak_import));\n'
        'extern void oblako_stream_transfer(const char *host,')
    proxy = replace_once(proxy, '    int https;\n    entry *entries;',
        '    int https;\n    int audio_mode;\n    entry *entries;')
    proxy = replace_once(proxy, '    int https;\n} stream_copy;',
        '    int https;\n    int audio_mode;\n} stream_copy;')
    proxy = replace_once(proxy, '        copy->https = s->https;',
        '        copy->https = s->https;\n        copy->audio_mode = s->audio_mode;')
    proxy = replace_once(proxy, 'yozora_proxy_status yozora_proxy_register_local(',
        '''void yozora_proxy_set_audio_mode(yozora_proxy *proxy, unsigned stream_id, int mode) {
    pthread_mutex_lock(&proxy->lock);
    for (int i = 0; i < YOZORA_PROXY_MAX_STREAMS; ++i) {
        stream *s = &proxy->streams[i];
        if (s->live && s->id == stream_id) {
            s->audio_mode = mode;
            break;
        }
    }
    pthread_mutex_unlock(&proxy->lock);
}

yozora_proxy_status yozora_proxy_register_local(''')
    proxy = replace_once(proxy, 'static int answer_playlist(transfer *t, const char *effective_url) {',
        'static int answer_playlist(transfer *t, const char *effective_url, int audio_mode) {')
    proxy = replace_once(proxy, '    char *stripped = NULL;\n    const char *source',
        '    char *stripped = NULL, *selected = NULL;\n    const char *source')
    proxy = replace_once(proxy, '    context.init = NULL;\n    if (t->proxy->transmux) {\n        stripped = strip_map(t->buffer, t->buffered,',
        '''    context.init = NULL;
#if defined(__APPLE__)
    if (audio_mode && oblako_select_hls_variant) {
        selected = oblako_select_hls_variant(source, source_length, audio_mode, &source_length);
        if (selected) source = selected;
    }
#else
    (void)audio_mode;
#endif
    if (t->proxy->transmux) {
        stripped = strip_map(source, source_length,''')
    proxy = replace_once(proxy, '    free(stripped);', '    free(stripped);\n    free(selected);')
    proxy = replace_once(proxy, '        if (!answer_playlist(&t, current)) {',
        '        if (!answer_playlist(&t, current, copy->audio_mode)) {')
    write("core/yozora_stream_proxy.c", proxy)
    proxy_header = pinned_file("core/yozora_stream_proxy.h").decode()
    proxy_header = replace_once(proxy_header, '/* a stream whose files come from the process',
        'void yozora_proxy_set_audio_mode(yozora_proxy *proxy, unsigned stream_id, int mode);\n'
        '/* a stream whose files come from the process')
    write("core/yozora_stream_proxy.h", proxy_header)

    loader = pinned_file("core/core/YozoraLoaderStrategy.cpp").decode()
    loader = replace_once(loader, "namespace WebCore {", '''#if defined(__APPLE__)
extern "C" void oblako_web_http(const char *host, int httpStatus, int error) __attribute__((weak_import));
#endif

namespace WebCore {''')
    loader = replace_once(loader, "        ResourceResponse parsed(response);", '''        ResourceResponse parsed(response);
#if defined(__APPLE__)
        if (oblako_web_http) {
            auto host = loader->url().host().utf8();
            oblako_web_http(host.data(), parsed.httpStatusCode(), 0);
        }
#endif''')
    loader = replace_once(loader, "        if (m_request.get() == &request)\n            fail(error);",
        '''        if (m_request.get() == &request) {
#if defined(__APPLE__)
            if (m_loader && oblako_web_http) {
                auto host = m_loader->url().host().utf8();
                oblako_web_http(host.data(), 0, error.errorCode());
            }
#endif
            fail(error);
        }''')
    write("core/core/YozoraLoaderStrategy.cpp", loader)

    # Keep upstream's loopback transport, with the bundled certificate roots.
    stream = pinned_file("app/YZStreamProxy.m").decode()
    stream = replace_once(stream, '#import "YZCertificates.h"\n', '')
    stream = replace_once(stream, '#import "YZStreamProxy.h"', '#import "YZStreamProxy.h"\n#import "OblakoPreferences.h"')
    stream = replace_once(stream, '[YZCertificates rootsPath]',
                          '[[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"]')
    stream = replace_once(stream, '        if (stream)\n            *stream = registered;\n        if (generation)\n            *generation = _generation;\n        return [NSURL URLWithString:[NSString stringWithUTF8String:local]];\n    }\n}\n\n- (NSURL *)localURLForMediaID:',
        '        yozora_proxy_set_audio_mode(_proxy, registered, OblakoPreferredAudioMode());\n'
        '        if (stream)\n            *stream = registered;\n        if (generation)\n            *generation = _generation;\n        return [NSURL URLWithString:[NSString stringWithUTF8String:local]];\n    }\n}\n\n- (NSURL *)localURLForMediaID:')
    write("app/YZStreamProxy.m", stream)

    plist = plistlib.loads(pinned_file("app/Info.plist"))
    plist.update(CFBundleDisplayName="soundwisp", CFBundleName="soundwisp",
                 CFBundleIdentifier="local.soundwisp.legacy", CFBundleExecutable="soundwisp",
                 CFBundleShortVersionString=VERSION, CFBundleVersion=VERSION, SoundwispRelease=RELEASE)
    for key in ("CFBundleURLTypes", "UILaunchStoryboardName", "UILaunchImages",
                "CFBundleDocumentTypes", "UTExportedTypeDeclarations", "UTImportedTypeDeclarations"):
        plist.pop(key, None)
    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        if key in plist:
            plist[key].pop("CFBundleAlternateIcons", None)
    plist["CFBundleDevelopmentRegion"] = "ru"
    plist["CFBundleLocalizations"] = list(LOCALIZATIONS)
    plist["UIRequiredDeviceCapabilities"] = ["armv7"]
    plist["UIBackgroundModes"] = ["audio"]
    plist["UIFileSharingEnabled"] = True
    write("app/Info.plist", plistlib.dumps(plist))

    for icon in sorted((ROOT / "Assets" / "Icons").glob("Icon*.png")):
        write(f"app/icons/{icon.name}", icon.read_bytes())
    for path in APP_SOURCES:
        write(f"app/{path.name}", path.read_bytes())

    for language in LOCALIZATIONS:
        strings = Path(f"{language}.lproj/Localizable.strings")
        (STAGE / "app" / strings.parent).mkdir(exist_ok=True)
        # UTF-16 with BOM is supported by Foundation on legacy iOS.
        write(f"app/{strings}", (ROOT / "Assets" / strings).read_text(encoding="utf-8").encode("utf-16"))

    write("tools/oblako.entitlements", plistlib.dumps({"dynamic-codesigning": True}))
    write("app/Oblako-NOTICE.txt", (ROOT / "NOTICE").read_bytes())

    web_deps = json.loads(pinned_file("core/web-deps.json"))
    # zlib.net removed the xz archive when it replaced this release.
    # Keep upstream's archive size and hash when using the MacPorts mirror.
    web_deps["zlib"]["url"] = "https://distfiles.macports.org/zlib/zlib-1.3.2.tar.xz"
    write("core/web-deps.json", json.dumps(web_deps, indent=2) + "\n")

    web_build = pinned_file("scripts/build_web_deps.py").decode()
    web_build = replace_once(web_build, "partial = bool(arches or only)", "partial = bool(only)")
    web_build = replace_once(web_build, '    if mode == "ios":\n        universal =',
                             '    if mode == "ios" and not arches:\n        universal =')
    web_build = replace_once(web_build, '    for arch in (("host",)',
                             '    ready = {}\n    for arch in (("host",)')
    web_build = replace_once(web_build, '            (prefix / "yozora-inputs.json").write_text(json.dumps(identity, indent=2) + "\\n")',
                             '            ready[prefix] = identity')
    web_build = replace_once(web_build, "    test(mode)", '''    test(mode, arches)
    for prefix, identity in ready.items():
        (prefix / "yozora-inputs.json").write_text(json.dumps(identity, indent=2) + "\\n")''')
    write("scripts/build_web_deps.py", web_build)

    web_probe = pinned_file("scripts/test_web_deps.py").decode()
    web_probe = replace_once(web_probe, "def test(mode):", "def test(mode, arches=()):")
    web_probe = replace_once(web_probe, 'else ("armv7", "arm64")):',
                             'else tuple(arches or ("armv7", "arm64"))):')
    web_probe = replace_once(web_probe, '    if mode == "ios":\n        tc =',
                             '    if mode == "ios" and not arches:\n        tc =')
    write("scripts/test_web_deps.py", web_probe)

    text_build = pinned_file("scripts/build_text_deps.sh").decode()
    text_build = replace_once(text_build, "yozora_slices=(armv7 arm64)", "yozora_slices=(armv7)")
    text_build = replace_once(text_build, 'else\n    mkdir -p "${yozora_build}/universal"',
                              'elif [[ "${#yozora_slices[@]}" -eq 2 ]]; then\n    mkdir -p "${yozora_build}/universal"')
    write("scripts/build_text_deps.sh", text_build)

    write("scripts/oblako_macos_webkit.py", (ROOT / "patch_macos_webkit.py").read_bytes())
    webcore = pinned_file("scripts/build_webcore_ios.sh").decode()
    webcore = replace_once(webcore, '# YOZORA_SLICES limits the build',
                           '''if [[ "$(uname -s)" == Darwin ]]; then
    python3 -B "${yozora_root}/scripts/oblako_macos_webkit.py" "${yozora_source}"
fi
# YOZORA_SLICES limits the build''')
    write("scripts/build_webcore_ios.sh", webcore)

    config = pinned_file("meow.toml").decode()
    config = replace_once(config, 'default = ["ipa-armv7", "ipa-arm64"]', 'default = ["ipa-armv7"]')
    config = replace_once(config, '''[step.text-deps]
run = [["bash", "scripts/build_text_deps.sh", "ios"]]
needs = ["core-deps"]''', '''[step.text-deps]
run = [["bash", "scripts/build_text_deps.sh", "ios"]]
needs = ["core-deps", "web-deps"]''')
    config = replace_once(config, ', "build/core/deps/arm64/text/lib/libharfbuzz.a"', '')
    config = replace_once(config, ', "build/core/deps/arm64/web/yozora-inputs.json"', '')
    web_start = config.index("[step.web-deps]")
    web_end = config.index("\n[", web_start + 1)
    web_step = config[web_start:web_end]
    web_step = replace_once(web_step, 'env = { ', 'env = { YOZORA_WEB_DEPS_ARCHES = "armv7", ')
    config = config[:web_start] + web_step + config[web_end:]
    head, tail = config.split("[target.app-armv7]", 1)
    target, rest = tail.split("[target.app-arm64]", 1)
    start = target.index("[[target.app-armv7.src]]")
    native = [f"app/{path.name}" for path in APP_SOURCES if path.suffix in {".m", ".c"}]
    target = target[:start] + '[[target.app-armv7.src]]\nfiles = ' + json.dumps(
        native + ["app/YZStreamProxy.m"]) + "\n\n"
    target = replace_once(target, '"-Icore/core"]', '"-Icore/core", "-I${DEPS}/armv7/web/include", "-I${DEPS}/armv7/web/include/libxml2"]')
    if platform.system() == "Darwin":
        target = replace_once(target, '"-Werror", "-Icore",',
                              '"-Werror", "-Wno-error=cast-function-type-mismatch", "-Icore",')
    target = replace_once(target, 'entitlements = "${ENTITLEMENTS}"',
                           'entitlements = "tools/oblako.entitlements"')
    target = replace_once(target, '"-framework", "CoreLocation",',
                           '"-framework", "MediaPlayer", "-framework", "ImageIO", "-framework", "CoreFoundation", "-framework", "CoreLocation",')
    if built_core:
        reuse_core(built_core)
        target = replace_once(target, 'needs = ["webcore-${slice}"]', 'needs = []')
    config = head + "[target.app-armv7]" + target + "[target.app-arm64]" + rest
    config = config.replace('"build/armv7/Yozora"', '"build/armv7/soundwisp"')
    config = config.replace('"build/armv7/Yozora.map"', '"build/armv7/soundwisp.map"')
    config = config.replace('build/${slice}/Yozora.map', 'build/${slice}/soundwisp.map', 1)
    # The armv7 IPA still runs the original Mach-O, signature and minimum-OS verification.
    config = replace_once(config, 'needs = ["app-armv7", "symbols-armv7"]', 'needs = ["app-armv7"]')
    start = config.index("[ipa.ipa-armv7]")
    end = config.index("[ipa.ipa-arm64]", start)
    ipa = config[start:end]
    parts = re.split(r"(?m)(?=^\[\[ipa\.ipa-armv7\.(?:file|tree)\]\]$)", ipa)
    ipa = replace_once(parts[0], 'output = "build/ipa/Yozora-armv7.ipa"\nprefix = "Payload/Yozora.app"',
                       f'output = "build/ipa/{IPA}"\nprefix = "Payload/soundwisp.app"')
    ipa += '''[[ipa.ipa-armv7.file]]
from = "LICENSE"
to = "LICENSE.txt"

[[ipa.ipa-armv7.file]]
from = "app/Oblako-NOTICE.txt"
to = "NOTICE.txt"

'''
    for language in LOCALIZATIONS:
        strings = f"{language}.lproj/Localizable.strings"
        ipa += f'[[ipa.ipa-armv7.file]]\nfrom = "app/{strings}"\nto = "{strings}"\n\n'
    for entry in parts[1:]:
        match = re.search(r'^to = "([^"]+)"', entry, flags=re.MULTILINE)
        if not match:
            continue
        name = match[1]
        if name == "Yozora":
            entry = replace_once(entry, 'to = "Yozora"', 'to = "soundwisp"')
        elif name.startswith("Default"):
            write(f"app/launch/{name}", (ROOT / "Assets" / "Launch" / name).read_bytes())
        elif not (name in {"Info.plist", "ca-bundle.crt", "fonts"} or
                  name.startswith(("NOTICE-", "LICENSE-", "Icon"))):
            continue
        ipa += entry
    config = config[:start] + ipa + "\n" + config[end:]
    write("meow.toml", config)


def reuse_core(previous):
    """Reuse an armv7 core produced with the same pinned source and soundwisp patches."""
    previous = previous.resolve()
    if previous == STAGE:
        raise ValueError("--built-core must identify a separate, completed build")
    head = run("git", "rev-parse", "HEAD", cwd=previous, capture=True).decode().strip()
    if head != REVISION:
        raise ValueError("The compiled core does not use the pinned Yozora revision")
    for name in ("core/core/yozora_core.cpp", "core/core/yozora_core.h", "core/yozora_stream_proxy.c", "core/yozora_stream_proxy.h",
                 "core/core/YozoraLoaderStrategy.cpp",
                 "core/web-deps.json", "scripts/build_webcore_ios.sh"):
        if (previous / name).read_bytes() != (STAGE / name).read_bytes():
            raise ValueError(f"The compiled core uses a different {name}; rebuild it")
    deps = "build/core/deps/armv7/web/include"
    if not (STAGE / deps).exists():
        (STAGE / deps).parent.mkdir(parents=True, exist_ok=True)
        (STAGE / deps).symlink_to(previous / deps, target_is_directory=True)
    (STAGE / "build/armv7").mkdir(parents=True, exist_ok=True)
    response = (previous / "build/armv7/link.rsp").read_bytes()
    if not response:
        raise ValueError("The compiled core has no armv7 link response")
    write("build/armv7/link.rsp", response)


def main():
    global STAGE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", default=UPSTREAM,
                        help="Upstream Git URL or local checkout containing the pinned revision")
    parser.add_argument("--prepare-only", action="store_true", help="Stage the patched tree without compiling")
    parser.add_argument("--work-dir", type=Path, default=STAGE,
                        help="Build tree (use a path without spaces if a dependency requires it)")
    parser.add_argument("--built-core", type=Path,
                        help="Reuse a separate armv7 core with identical pinned source and patches")
    args = parser.parse_args()
    STAGE = args.work_dir.resolve()
    prepare(args.source, args.built_core)
    print(f"Prepared {STAGE}", flush=True)
    if args.prepare_only:
        return
    missing = [tool for tool in ("meow", "cmake", "ninja", "ldid") if not shutil.which(tool)]
    if missing:
        parser.exit(1, "Missing build tools: " + ", ".join(missing) + "\n")
    run("meow", "build", "ipa-armv7", cwd=STAGE)
    ipa = STAGE / "build" / "ipa" / IPA
    output = ROOT / "build" / ipa.name
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ipa, output)
    print(output)


if __name__ == "__main__":
    main()
