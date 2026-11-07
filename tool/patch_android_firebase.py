#!/usr/bin/env python3
"""Adds the Google Services Gradle plugin to the generated Android project, so Firebase
(push notifications) can read android/app/google-services.json.

Usage: patch_android_firebase.py <android-folder>
The plugin version is read from Google's Maven index at build time, so it stays compatible with
whatever Android Gradle Plugin Flutter generates. It stops with an error, instead of guessing,
if Flutter's template ever changes shape.
"""
import pathlib
import re
import sys
import urllib.request

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else 'android')
FALLBACK = '4.4.2'
INDEX = 'https://dl.google.com/dl/android/maven2/com/google/gms/google-services/maven-metadata.xml'


def fail(msg):
    print(f'ERROR: {msg}', file=sys.stderr)
    sys.exit(1)


def plugin_version():
    try:
        xml = urllib.request.urlopen(INDEX, timeout=20).read().decode()
        versions = re.findall(r'<version>(\d+\.\d+\.\d+)</version>', xml)  # plain releases only
        if versions:
            return sorted(versions, key=lambda v: tuple(int(x) for x in v.split('.')))[-1]
    except Exception as e:  # noqa: BLE001 - any network problem means: use the known-good version
        print(f'note: could not read the plugin index ({e}); using {FALLBACK}')
    return FALLBACK


def patch_settings(path, version):
    s = path.read_text()
    if 'com.google.gms.google-services' in s:
        return
    if path.suffix == '.kts':
        pat = r'^(\s*)id\("com\.android\.application"\)\s+version\s+"[^"]+"\s+apply\s+false\s*$'
        line = '\\1id("com.google.gms.google-services") version "%s" apply false' % version
    else:
        pat = r'^(\s*)id\s+"com\.android\.application"\s+version\s+"[^"]+"\s+apply\s+false\s*$'
        line = '\\1id "com.google.gms.google-services" version "%s" apply false' % version
    m = re.search(pat, s, re.M)
    if not m:
        fail(f'could not find the com.android.application plugin line in {path.name}')
    s = s[:m.end()] + '\n' + re.sub(pat, line, m.group(0), flags=re.M) + s[m.end():]
    path.write_text(s)


def patch_app(path):
    s = path.read_text()
    if 'com.google.gms.google-services' in s:
        return
    if path.suffix == '.kts':
        pat = r'^(\s*)id\("dev\.flutter\.flutter-gradle-plugin"\)\s*$'
        add = '\\1id("com.google.gms.google-services")'
    else:
        pat = r'^(\s*)id\s+"dev\.flutter\.flutter-gradle-plugin"\s*$'
        add = '\\1id "com.google.gms.google-services"'
    m = re.search(pat, s, re.M)
    if not m:
        fail(f'could not find the flutter-gradle-plugin line in {path.name}')
    s = s[:m.end()] + '\n' + re.sub(pat, add, m.group(0), flags=re.M) + s[m.end():]
    path.write_text(s)


def find(*names):
    for n in names:
        p = ROOT / n
        if p.exists():
            return p
    fail(f'none of {names} found in {ROOT}')


version = plugin_version()
patch_settings(find('settings.gradle.kts', 'settings.gradle'), version)
patch_app(find('app/build.gradle.kts', 'app/build.gradle'))
print(f'Firebase (Google Services plugin {version}) added to {ROOT}')
