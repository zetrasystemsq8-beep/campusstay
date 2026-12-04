#!/usr/bin/env python3
"""Turns off Android's "lintVital" checks in every module of the generated Android project.

Why: those checks only report style tips, but with some plugins (Firebase) Android's own lint crashes
under the build's Java version ("List.removeLast ... this is a bug in lint") and fails the whole build.
The app is unchanged by this. It stops with an error if the build file is not where it expects.
"""
import pathlib
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else 'android')
MARK = 'lintVital'

KTS = """
// Added by CI: lintVital crashes inside Android's own lint with some plugins, and only reports style tips.
subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) enabled = false
    }
}
"""
GROOVY = """
// Added by CI: lintVital crashes inside Android's own lint with some plugins, and only reports style tips.
subprojects {
    tasks.configureEach { task ->
        if (task.name.startsWith('lintVital')) task.enabled = false
    }
}
"""

for name, snippet in (('build.gradle.kts', KTS), ('build.gradle', GROOVY)):
    p = ROOT / name
    if p.exists():
        s = p.read_text()
        if MARK in s:
            print(f'already patched: {p}')
        else:
            p.write_text(s.rstrip('\n') + '\n' + snippet)
            print(f'lintVital turned off in {p}')
        sys.exit(0)
print(f'ERROR: no build.gradle(.kts) found in {ROOT}', file=sys.stderr)
sys.exit(1)
