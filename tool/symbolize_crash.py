#!/usr/bin/env python3
"""Adds function names to a crash report of the app.

A report (`lpt_crash_<date>_<time>_<pid>.txt`, written by
`windows/runner/crash_report.cpp`) gives each call as `module+offset`. This
script prints the report with the nearest function below each offset:

- of the runner and the plugins, with the symbols of that release
  (`lab_protocol_timer_<version>_symbols.zip`, or the folder where it was
  unpacked);
- of `flutter_windows.dll`, with the symbols of the engine of that Flutter
  version, which it downloads (about 250 MB, kept in a cache folder). The
  symbols zip says which engine it is; without the zip, give `--flutter`.

    python tool/symbolize_crash.py lpt_crash_2026-12-04_204226_24176.txt --symbols lab_protocol_timer_1.5.5_symbols.zip
    python tool/symbolize_crash.py lpt_crash_2026-12-04_204226_24176.txt --flutter 3.47.9

It needs `llvm-pdbutil` and `llvm-undname` (LLVM tools) on the PATH. Several
functions with the same machine code share one address, so a line can name
more than one. A function inlined into another shows as the outer one, and
the engine has public symbols only.
"""

import argparse
import bisect
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

ENGINE = 'flutter_windows.dll'
# How many of the functions that share an address are named.
SHOWN = 4
ENGINE_VERSION_URL = 'https://raw.githubusercontent.com/flutter/flutter/{version}/bin/internal/engine.version'
ENGINE_ZIP_URL = 'https://storage.googleapis.com/flutter_infra_release/flutter/{engine}/windows-x64-release/windows-x64-flutter.zip'

# A place in the report, and the records of a PDB dump that name code.
PLACE = re.compile(r'([\w.\-]+\.(?:exe|dll))\+0x([0-9a-f]+)', re.IGNORECASE)
PUBLIC = re.compile(r'\| S_PUB32 \[size = \d+\] `(.*)`\s*$')
PROCEDURE = re.compile(r'\| S_[GL]PROC32(?:_ID)? \[size = \d+\] `(.*)`\s*$')
ADDRESS = re.compile(r'addr = (\d+):(\d+)')


def engine_of(flutter_version):
    """The engine revision of a Flutter version, as its tag says."""
    url = ENGINE_VERSION_URL.format(version=flutter_version)
    with urllib.request.urlopen(url) as response:
        return response.read().decode().strip()


def fetch_engine(engine, folder):
    """Leaves the DLL and its PDB of an engine revision in [folder]."""
    dll, pdb = folder / ENGINE, folder / (ENGINE + '.pdb')
    if dll.exists() and pdb.exists():
        return dll, pdb
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / 'engine.zip'
    print(f'Downloading the engine {engine}...', file=sys.stderr)
    with urllib.request.urlopen(ENGINE_ZIP_URL.format(engine=engine)) as response, open(archive, 'wb') as out:
        shutil.copyfileobj(response, out)
    with zipfile.ZipFile(archive) as z:
        z.extract(ENGINE, folder)
        z.extract(ENGINE + '.pdb', folder)
    archive.unlink()
    return dll, pdb


def link_timestamp(dll):
    """The link timestamp of a DLL, which the report gives for each module."""
    data = dll.read_bytes()[:4096]
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    return struct.unpack_from('<I', data, pe + 8)[0]


def pdbutil(pdb, what):
    """The lines of a dump of [pdb]."""
    return subprocess.run(['llvm-pdbutil', 'dump', what, str(pdb)],
                          capture_output=True, text=True, errors='replace', check=True).stdout.split('\n')


def read_symbols(pdb, procedures):
    """The code a PDB names, as (offset in the module, name), sorted.

    The public symbols and, with [procedures], the functions of each object
    file too, which include those that are not public (static, or in an
    unnamed namespace) and come with their readable name.
    """
    sections = [int(found.group(1), 16)
                for found in (re.search(r'^\s*([0-9A-F]+) virtual address', line, re.IGNORECASE)
                              for line in pdbutil(pdb, '--section-headers')) if found]
    named = {}
    dumps = [(pdbutil(pdb, '--publics'), PUBLIC)]
    if procedures:
        # After the publics: at the same address the readable name stays.
        dumps.append((pdbutil(pdb, '--symbols'), PROCEDURE))
    for dump, record in dumps:
        replaced = set()
        for line, following in zip(dump, dump[1:]):
            name, address = record.search(line), ADDRESS.search(following)
            if not (name and address):
                continue
            section, offset = int(address.group(1)), int(address.group(2))
            if not 1 <= section <= len(sections):
                continue
            place = sections[section - 1] + offset
            if record is PROCEDURE and place not in replaced:
                replaced.add(place)
                named[place] = []
            if name.group(1) not in named.setdefault(place, []):
                named[place].append(name.group(1))
    return sorted((place, name) for place, names in named.items() for name in names)


def engine_symbols(pdb, folder):
    """The symbols of the engine, read once and kept next to it."""
    table = folder / 'symbols.tsv'
    if not table.exists():
        print('Reading the symbols of the engine...', file=sys.stderr)
        table.write_text(''.join(f'{offset:x}\t{name}\n' for offset, name in read_symbols(pdb, procedures=False)))
    symbols = []
    for line in table.read_text(errors='replace').split('\n'):
        if '\t' in line:
            offset, name = line.split('\t', 1)
            symbols.append((int(offset, 16), name))
    return symbols


def demangle(names):
    """The readable form of MSVC symbol names."""
    mangled = [n for n in names if n.startswith('?')]
    readable = {n: n for n in names}
    for start in range(0, len(mangled), 200):
        part = mangled[start:start + 200]
        out = subprocess.run(['llvm-undname', *part], capture_output=True, text=True, check=True).stdout.split('\n')
        for i, line in enumerate(out[:-1]):
            if line in readable and out[i + 1]:
                readable[line] = out[i + 1]
    return readable


def names_at(symbols, offset):
    """How far [offset] is into its function, and the names that share it."""
    offsets = [place for place, _ in symbols]
    index = bisect.bisect_right(offsets, offset) - 1
    if index < 0:
        return 0, []
    start = symbols[index][0]
    first = bisect.bisect_left(offsets, start)
    return offset - start, [name for _, name in symbols[first:index + 1]]


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('report', type=pathlib.Path, help='the lpt_crash_*.txt file')
    parser.add_argument('--symbols', type=pathlib.Path,
                        help='lab_protocol_timer_<version>_symbols.zip of the release, or the folder where it was unpacked')
    which = parser.add_mutually_exclusive_group()
    which.add_argument('--flutter', help='the Flutter version the app was built with, as the release notes say (3.47.9)')
    which.add_argument('--engine', help='the engine revision, instead of the Flutter version')
    parser.add_argument('--cache', type=pathlib.Path, default=pathlib.Path.home() / '.cache' / 'lpt_symbols',
                        help='where the symbols of the engine are kept')
    args = parser.parse_args()
    if not (args.symbols or args.flutter or args.engine):
        parser.error('give --symbols, --flutter or both')

    for tool in ('llvm-pdbutil', 'llvm-undname'):
        if shutil.which(tool) is None:
            sys.exit(f'{tool} is not on the PATH: install the LLVM tools')

    report = args.report.read_text(encoding='utf-8', errors='replace').split('\n')
    modules = {found.group(1).lower() for line in report for found in PLACE.finditer(line)}
    # The symbols of each module of the report that has them, by its name.
    tables = {}

    engine = args.engine or (engine_of(args.flutter) if args.flutter else None)
    with tempfile.TemporaryDirectory() as unpacked:
        folder = args.symbols
        if folder and folder.is_file():
            with zipfile.ZipFile(folder) as z:
                z.extractall(unpacked)
            folder = pathlib.Path(unpacked)
        if folder:
            notes = folder / 'README.txt'
            about = notes.read_text(errors='replace') if notes.exists() else ''
            version = re.search(r'lab_protocol_timer (\d+\.\d+\.\d+)', about)
            reported = re.search(r'Lab Protocol Timer (\d+\.\d+\.\d+)', report[0])
            if version and reported and version.group(1) != reported.group(1):
                print(f'WARNING: the report comes from version {reported.group(1)} and these symbols are of '
                      f'{version.group(1)}: the names of the runner and the plugins are wrong.', file=sys.stderr)
            if not engine:
                revision = re.search(r'engine ([0-9a-f]{40})', about)
                engine = revision.group(1) if revision else None
            for pdb in sorted(folder.glob('*.pdb')):
                for module in modules:
                    if module.rsplit('.', 1)[0] == pdb.stem.lower():
                        tables[module] = read_symbols(pdb, procedures=True)

    if engine and ENGINE in modules:
        cache = args.cache / engine
        dll, pdb = fetch_engine(engine, cache)
        built = link_timestamp(dll)
        for line in report:
            stamp = re.search(re.escape(ENGINE) + r' base=.* timestamp=0x([0-9a-f]+)', line, re.IGNORECASE)
            if stamp and int(stamp.group(1), 16) != built:
                print(f'WARNING: the report comes from another build of the engine (timestamp 0x{stamp.group(1)}, '
                      f'these symbols are of 0x{built:08x}): the names of {ENGINE} are wrong.', file=sys.stderr)
        tables[ENGINE] = engine_symbols(pdb, cache)
    elif ENGINE in modules:
        print(f'The engine is not known (give --flutter): the places in {ENGINE} stay as they are.', file=sys.stderr)

    def names_of(found):
        symbols = tables.get(found.group(1).lower())
        return names_at(symbols, int(found.group(2), 16)) if symbols else (0, [])

    wanted = set()
    for line in report:
        for found in PLACE.finditer(line):
            wanted.update(names_of(found)[1][:SHOWN])
    readable = demangle(sorted(wanted))

    for line in report:
        found = PLACE.search(line)
        distance, names = names_of(found) if found else (0, [])
        if not names:
            print(line)
            continue
        where = ' | '.join(readable.get(n, n) for n in names[:SHOWN])
        more = f' (and {len(names) - SHOWN} more with the same code)' if len(names) > SHOWN else ''
        print(f'{line}  ->  {where}{more} +0x{distance:x}')


if __name__ == '__main__':
    main()
