#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Adapt the pinned Yozora sources to the legacy SDK on macOS."""

import hashlib
from pathlib import Path
import sys

root = Path(sys.argv[1])


def patch(relative, digest, old, new):
    path = root / relative
    source = path.read_bytes()
    if new in source:
        return
    if hashlib.sha256(source).hexdigest() != digest or source.count(old) != 1:
        raise SystemExit(f"Unexpected WebKit source: {path}")
    path.write_bytes(source.replace(old, new, 1))


patch("CMakeLists.txt", "6261cdbed79a26d31a1a4c04811eadddc69dbccb4d0770db63f6c348375890a4",
      b'if (CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin")\n    # Resolve the SDK',
      b'if (CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin" AND NOT PORT STREQUAL "Yozora")\n    # Resolve the SDK')
patch("Source/WTF/wtf/Assertions.cpp", "c17fd08a6a9fb83ee741e1564fb4ba514d51491ff8cd8fbcbe1a979ad190beb8",
      b"#include <wtf/OSObjectPtr.h>\n#endif",
      b"#endif\n\n#if PLATFORM(COCOA)\n#include <wtf/OSObjectPtr.h>\n#endif")
patch("Source/JavaScriptCore/API/JSBase.h", "ba9466ac85ad50ea05cb43ae6ae93f42a6764980f93627b0e67330ef0c8ff8c4",
      b"#if JSC_OBJC_API_ENABLED\n#if defined(__cplusplus)\n// In C++",
      b"#if JSC_OBJC_API_ENABLED && (defined(__cplusplus) || defined(CF_ENUM))\n#if defined(__cplusplus)\n// In C++")
# DirectConvolver uses vDSP only in the Accelerate branch. Yozora uses the
# generic implementation, which also avoids the SDK 5.1 vForce declaration.
patch("Source/WebCore/platform/audio/DirectConvolver.cpp", "10114fdc2902d27f5d28686c5ab651c7128549f0b126afa7bc3ccdd2ec2059f8",
      b"#if OS(DARWIN)\n#include <Accelerate/Accelerate.h>",
      b"#if USE(ACCELERATE)\n#include <Accelerate/Accelerate.h>")
