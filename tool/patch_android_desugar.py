#!/usr/bin/env python3
"""Turns on Java "core library desugaring" in the generated Android app. The notification library
(flutter_local_notifications) needs it, or the build stops. Safe to run twice; stops with an error
if Flutter's build file does not look as expected.

Usage: patch_android_desugar.py <android-folder>
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else 'android')
LIB = 'com.android.tools:desugar_jdk_libs:2.1.4'


def fail(msg):
    print(f'ERROR: {msg}', file=sys.stderr)
    sys.exit(1)


kts, groovy = ROOT / 'app' / 'build.gradle.kts', ROOT / 'app' / 'build.gradle'
if kts.exists():
    p, enable, dep = kts, 'isCoreLibraryDesugaringEnabled = true', f'\ndependencies {{\n    coreLibraryDesugaring("{LIB}")\n}}\n'
elif groovy.exists():
    p, enable, dep = groovy, 'coreLibraryDesugaringEnabled true', f"\ndependencies {{\n    coreLibraryDesugaring '{LIB}'\n}}\n"
else:
    fail(f'no app/build.gradle(.kts) in {ROOT}')

s = p.read_text()
if 'coreLibraryDesugaring' in s:
    print(f'already patched: {p}')
    sys.exit(0)
pat = r'^(\s*)compileOptions\s*\{\s*$'
m = re.search(pat, s, re.M)
if not m:
    fail('could not find compileOptions { } in the app build file')
s = s[:m.end()] + '\n' + m.group(1) + '    ' + enable + s[m.end():]
p.write_text(s.rstrip('\n') + '\n' + dep)
print(f'desugaring turned on in {p}')
