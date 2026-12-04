#!/usr/bin/env python3
"""Adds the function names of the Flutter engine to a crash report of the app.

A report (`lpt_crash_<date>_<time>_<pid>.txt`, written by
`windows/runner/crash_report.cpp`) gives each call as `module+offset`. For
`flutter_windows.dll` this script downloads the symbols of the engine of that
Flutter version (about 250 MB, kept in a cache folder) and prints the report
with the nearest function below each offset:

    python tool/symbolize_crash.py lpt_crash_2026-12-04_204226_24176.txt --flutter 3.47.9

It needs `llvm-pdbutil` and `llvm-undname` (LLVM tools) on the PATH. Several
functions with the same machine code share one address, so a line can name
more than one. The names are those of the public symbols: a function inlined
into another shows as the outer one.
"""

import argparse
import bisect
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import urllib.request
import zipfile

MODULE = 'flutter_windows.dll'
# How many of the functions that share an address are named.
SHOWN = 4
ENGINE_VERSION_URL = 'https://raw.githubusercontent.com/flutter/flutter/{version}/bin/internal/engine.version'
ENGINE_ZIP_URL = 'https://storage.googleapis.com/flutter_infra_release/flutter/{engine}/windows-x64-release/windows-x64-flutter.zip'


def engine_of(flutter_version):
    """The engine revision of a Flutter version, as its tag says."""
    url = ENGINE_VERSION_URL.format(version=flutter_version)
    with urllib.request.urlopen(url) as response:
        return response.read().decode().strip()


def fetch_engine(engine, folder):
    """Leaves the DLL and its PDB of an engine revision in [folder]."""
    dll, pdb = folder / MODULE, folder / (MODULE + '.pdb')
    if dll.exists() and pdb.exists():
        return dll, pdb
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / 'engine.zip'
    print(f'Downloading the engine {engine}...', file=sys.stderr)
    with urllib.request.urlopen(ENGINE_ZIP_URL.format(engine=engine)) as response, open(archive, 'wb') as out:
        shutil.copyfileobj(response, out)
    with zipfile.ZipFile(archive) as z:
        z.extract(MODULE, folder)
        z.extract(MODULE + '.pdb', folder)
    archive.unlink()
    return dll, pdb


def pe_layout(dll):
    """The link timestamp of a DLL and the address of each of its sections."""
    data = dll.read_bytes()[:8192]
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    sections = struct.unpack_from('<H', data, pe + 6)[0]
    timestamp = struct.unpack_from('<I', data, pe + 8)[0]
    optional = struct.unpack_from('<H', data, pe + 20)[0]
    offset = pe + 24 + optional
    addresses = []
    for _ in range(sections):
        addresses.append(struct.unpack_from('<I', data, offset + 12)[0])
        offset += 40
    return timestamp, addresses


def load_symbols(dll, pdb, folder):
    """The public symbols of the engine as (offset, mangled name), sorted."""
    table = folder / 'symbols.tsv'
    if not table.exists():
        print('Reading the symbols...', file=sys.stderr)
        _, sections = pe_layout(dll)
        dump = subprocess.run(['llvm-pdbutil', 'dump', '--publics', str(pdb)],
                              capture_output=True, text=True, errors='replace', check=True).stdout.split('\n')
        symbols = []
        for line, following in zip(dump, dump[1:]):
            name = re.search(r'`(.*)`', line)
            address = re.search(r'addr = (\d+):(\d+)', following)
            if name and address:
                section, offset = int(address.group(1)), int(address.group(2))
                if 1 <= section <= len(sections):
                    symbols.append((sections[section - 1] + offset, name.group(1)))
        symbols.sort()
        table.write_text(''.join(f'{offset:x}\t{name}\n' for offset, name in symbols))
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


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('report', type=pathlib.Path, help='the lpt_crash_*.txt file')
    which = parser.add_mutually_exclusive_group(required=True)
    which.add_argument('--flutter', help='the Flutter version the app was built with, as the release notes say (3.47.9)')
    which.add_argument('--engine', help='the engine revision, instead of the Flutter version')
    parser.add_argument('--cache', type=pathlib.Path, default=pathlib.Path.home() / '.cache' / 'lpt_symbols',
                        help='where the symbols are kept')
    args = parser.parse_args()

    for tool in ('llvm-pdbutil', 'llvm-undname'):
        if shutil.which(tool) is None:
            sys.exit(f'{tool} is not on the PATH: install the LLVM tools')

    report = args.report.read_text(encoding='utf-8', errors='replace').split('\n')
    engine = args.engine or engine_of(args.flutter)
    folder = args.cache / engine
    dll, pdb = fetch_engine(engine, folder)

    built, _ = pe_layout(dll)
    for line in report:
        stamp = re.search(re.escape(MODULE) + r' base=.* timestamp=0x([0-9a-f]+)', line, re.IGNORECASE)
        if stamp and int(stamp.group(1), 16) != built:
            print(f'WARNING: the report comes from another build of the engine (timestamp 0x{stamp.group(1)}, '
                  f'these symbols are of 0x{built:08x}): the names below are wrong.', file=sys.stderr)

    symbols = load_symbols(dll, pdb, folder)
    offsets = [offset for offset, _ in symbols]
    place = re.compile(re.escape(MODULE) + r'\+0x([0-9a-f]+)', re.IGNORECASE)

    def names_at(offset):
        """How far [offset] is into its function, and the names that share it."""
        index = bisect.bisect_right(offsets, offset) - 1
        if index < 0:
            return 0, []
        start = symbols[index][0]
        first = bisect.bisect_left(offsets, start)
        return offset - start, [name for _, name in symbols[first:index + 1]]

    wanted = set()
    for line in report:
        for found in place.finditer(line):
            wanted.update(names_at(int(found.group(1), 16))[1][:SHOWN])
    readable = demangle(sorted(wanted))

    for line in report:
        found = place.search(line)
        if not found:
            print(line)
            continue
        distance, names = names_at(int(found.group(1), 16))
        where = ' | '.join(readable.get(n, n) for n in names[:SHOWN]) or '?'
        more = f' (and {len(names) - SHOWN} more with the same code)' if len(names) > SHOWN else ''
        print(f'{line}  ->  {where}{more} +0x{distance:x}')


if __name__ == '__main__':
    main()
