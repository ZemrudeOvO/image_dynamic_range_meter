#!/usr/bin/env python3
"""Compare the C layout of every generated struct with its Odin counterpart.

The generated Odin bindings must describe exactly the same memory layout as the
C header.  This script builds two tiny programs - one in C, one in Odin - that
print sizeof/alignof/offsetof for every field and compares the results.
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# cimgui sources: git submodule, pinned to tag 1.93dock (see .gitmodules).
CIMGUI = ROOT / "cimgui"
# Project-owned Odin bindings package (generated file + static library).
BINDINGS = ROOT / "bindings" / "cimgui" / "cimgui.odin"
LIBRARY = ROOT / "bindings" / "cimgui" / "libcimgui.a"

FIELD_RE = re.compile(r"^\t([A-Za-z_]\w*): (.+),$")


def parse_odin_structs(path: Path) -> dict[str, list[str]]:
    structs: dict[str, list[str]] = {}
    current: str | None = None
    in_union = False
    for line in path.read_text().splitlines():
        match = re.match(r"^([A-Za-z_]\w*) :: struct \{\}$", line)
        if match:
            structs[match.group(1)] = []
            continue
        match = re.match(r"^([A-Za-z_]\w*) :: struct \{$", line)
        if match:
            current = match.group(1)
            structs[current] = []
            continue
        if current is None:
            continue
        if line == "}":
            current = None
            in_union = False
            continue
        if "#raw_union" in line:
            in_union = True
            continue
        if in_union:
            if line.startswith("\t}"):
                in_union = False
            continue
        match = FIELD_RE.match(line)
        if match:
            structs[current].append(match.group(1))
    # Only real (non-opaque) structs can be layout-checked.
    return {name: fields for name, fields in structs.items() if fields}


def odin_ident(name: str) -> str:
    return name


def generate_programs(structs: dict[str, list[str]], directory: Path) -> tuple[Path, Path]:
    c_path = directory / "layout.c"
    odin_path = directory / "layout.odin"

    c_lines = [
        '#include <stdio.h>',
        '#include <stddef.h>',
        '#include "cimgui.h"',
        "int main(void) {",
    ]
    odin_lines = [
        "package main",
        'import "core:fmt"',
        'import cimgui "cimgui"',
        "main :: proc() {",
    ]

    for name, fields in structs.items():
        c_lines.append(f'    printf("{name}|size|%zu\\n", sizeof({name}));')
        c_lines.append(f'    printf("{name}|align|%zu\\n", _Alignof({name}));')
        odin_lines.append(
            f'\tfmt.printf("{name}|size|%d\\n", size_of(cimgui.{name}));'
        )
        odin_lines.append(
            f'\tfmt.printf("{name}|align|%d\\n", align_of(cimgui.{name}));'
        )
        for field in fields:
            if field == "_anon":
                continue
            c_lines.append(
                f'    printf("{name}|{field}|%zu\\n", offsetof({name}, {field}));'
            )
            odin_lines.append(
                f'\tfmt.printf("{name}|{field}|%d\\n", offset_of(cimgui.{name}, {odin_ident(field)}));'
            )

    c_lines.append("    return 0;")
    c_lines.append("}")
    odin_lines.append("}")

    c_path.write_text("\n".join(c_lines) + "\n")
    odin_path.write_text("\n".join(odin_lines) + "\n")
    return c_path, odin_path


def run(cmd: list[str], cwd: Path) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)


def parse_output(text: str) -> dict[tuple[str, str], int]:
    result: dict[tuple[str, str], int] = {}
    for line in text.splitlines():
        parts = line.strip().split("|")
        if len(parts) != 3:
            continue
        struct, field, value = parts
        try:
            result[(struct, field)] = int(value)
        except ValueError:
            pass
    return result


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="cimgui-layout-") as tmp:
        tmp_path = Path(tmp)
        package = tmp_path / "cimgui"
        package.mkdir()
        shutil.copy(BINDINGS, package / "cimgui.odin")
        shutil.copy(LIBRARY, package / "libcimgui.a")

        structs = parse_odin_structs(BINDINGS)
        c_path, _ = generate_programs(structs, tmp_path)

        c_bin = tmp_path / "layout_c"
        result = run(
            [
                "clang",
                "-x", "c",
                "-std=c11",
                "-DCIMGUI_DEFINE_ENUMS_AND_STRUCTS=1",
                "-I", str(CIMGUI),
                "-I", str(CIMGUI / "imgui"),
                str(c_path),
                "-o", str(c_bin),
            ],
            tmp_path,
        )
        if result.returncode != 0:
            sys.stderr.write(result.stderr)
            return 1

        odin_bin = tmp_path / "layout_odin"
        result = run(
            ["odin", "build", ".", "-out:" + str(odin_bin), "-build-mode:exe"],
            tmp_path,
        )
        if result.returncode != 0:
            sys.stderr.write(result.stderr)
            sys.stderr.write(result.stdout)
            return 1

        c_out = run([str(c_bin)], tmp_path)
        odin_out = run([str(odin_bin)], tmp_path)
        if c_out.returncode != 0 or odin_out.returncode != 0:
            sys.stderr.write(c_out.stderr + odin_out.stderr)
            return 1

        c_layout = parse_output(c_out.stdout)
        odin_layout = parse_output(odin_out.stdout)

        mismatches: list[str] = []
        for key in sorted(set(c_layout) | set(odin_layout)):
            c_value = c_layout.get(key)
            odin_value = odin_layout.get(key)
            if c_value != odin_value:
                mismatches.append(f"{key[0]}.{key[1]}: C={c_value} Odin={odin_value}")

        if mismatches:
            print(f"{len(mismatches)} layout mismatch(es):")
            for mismatch in mismatches:
                print("  " + mismatch)
            return 1

        print(f"layout OK: {len(structs)} structs, "
              f"{len(c_layout) - 2 * len(structs)} fields compared")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
