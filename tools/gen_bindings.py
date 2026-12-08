#!/usr/bin/env python3
"""Generate Odin bindings for the cimgui git submodule.

The cimgui repository ships a machine readable description of its C API in
``cimgui/generator/output`` (a git submodule pinned to tag 1.93dock, see
``.gitmodules``).  This script consumes those JSON files and emits
``bindings/cimgui/cimgui.odin``.

Only the *public* Dear ImGui API is bound (the header is generated with
imgui_internal.h support, but the internal API deliberately stays unbound).
Struct layouts are taken field by field from the same JSON and are checked
against a C program by ``tools/verify_layout.py``.
"""

from __future__ import annotations

import json
import re
import sys
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# cimgui sources: git submodule, pinned to tag 1.93dock (see .gitmodules).
CIMGUI = ROOT / "cimgui"
# Generated bindings live in the project-owned Odin package.
OUTPUT = ROOT / "bindings" / "cimgui" / "cimgui.odin"

# ---------------------------------------------------------------------------
# Odin helpers
# ---------------------------------------------------------------------------

ODIN_KEYWORDS = {
    "asm", "auto_cast", "bit_field", "bit_set", "break", "case", "cast",
    "continue", "defer", "distinct", "do", "dynamic", "else", "enum",
    "fallthrough", "for", "foreign", "if", "import", "in", "map", "matrix",
    "not_in", "or_else", "or_return", "package", "proc", "return", "struct",
    "switch", "transmute", "typeid", "union", "using", "when", "where",
}

BASIC_TYPES = {
    "void": "void",
    "bool": "bool",
    "char": "u8",
    "signed char": "i8",
    "unsigned char": "u8",
    "short": "i16",
    "short int": "i16",
    "signed short": "i16",
    "unsigned short": "u16",
    "unsigned short int": "u16",
    "int": "i32",
    "signed int": "i32",
    "unsigned int": "u32",
    "long": "i64",          # LP64 on macOS/Linux; not used by the public API
    "long int": "i64",
    "unsigned long": "u64",
    "long long": "i64",
    "signed long long": "i64",
    "unsigned long long": "u64",
    "float": "f32",
    "double": "f64",
    "size_t": "uintptr",
    "intptr_t": "intptr",
    "uintptr_t": "uintptr",
    "va_list": "rawptr",
}

SCALAR_ALIASES = OrderedDict([
    ("ImS8", "i8"),
    ("ImU8", "u8"),
    ("ImS16", "i16"),
    ("ImU16", "u16"),
    ("ImS32", "i32"),
    ("ImU32", "u32"),
    ("ImS64", "i64"),
    ("ImU64", "u64"),
    ("ImGuiID", "u32"),
    ("ImTextureID", "u64"),
    ("ImDrawIdx", "u16"),
    ("ImWchar16", "u16"),
    ("ImWchar32", "u32"),
    ("ImWchar", "u16"),
    ("ImFontAtlasRectId", "i32"),
    ("ImGuiSelectionUserData", "i64"),
    ("ImFileHandle", "rawptr"),
    # Internal flag type that is still exposed by one public struct field.
    ("ImDrawTextFlags", "i32"),
])

# Enum-like C types that are passed around as plain integers.  They are bound
# as distinct integers so that the Odin compiler still catches accidental
# mixing of unrelated flags, while keeping bitwise operations available.
ENUM_BASE = "i32"

CALLBACK_NAMES = {
    "ImDrawCallback",
    "ImGuiInputTextCallback",
    "ImGuiSizeCallback",
    "ImGuiMemAllocFunc",
    "ImGuiMemFreeFunc",
}

# cimgui exposes C_ versions of the few non-POD helper structs.  They are
# typedef aliases of the canonical names in C, and the binding folds them
# back to the canonical Odin type.
C_ALIAS_MAP = {
    "ImVec2_c": "ImVec2",
    "ImVec4_c": "ImVec4",
    "ImColor_c": "ImColor",
    "ImTextureRef_c": "ImTextureRef",
    "ImRect_c": "ImRect",
    "ImVec2i_c": "ImVec2i",
    "ImVec2ih": "ImVec2ih",
}

# ---------------------------------------------------------------------------
# Small C type parser
# ---------------------------------------------------------------------------


def strip_qualifiers(text: str) -> str:
    text = re.sub(r"\bconst\b", "", text)
    text = re.sub(r"\bvolatile\b", "", text)
    text = re.sub(r"\brestrict\b", "", text)
    return re.sub(r"\s+", " ", text).strip()


def split_top_level(text: str) -> list[str]:
    parts: list[str] = []
    depth = 0
    current = ""
    for ch in text:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append(current)
            current = ""
        else:
            current += ch
    if current.strip():
        parts.append(current)
    return parts


_FUNC_PTR_RE = re.compile(r"^(.*?)\(\s*\*\s*([A-Za-z_]\w*)?\s*\)\s*\((.*)\)$", re.S)
_ARRAY_SUFFIX_RE = re.compile(r"(.*?)((?:\[\s*\d*\s*\])+)$", re.S)
_NAME_RE = re.compile(r"^(.*?)([A-Za-z_]\w*)\s*((?:\[\s*\d*\s*\])*)$", re.S)

_LAST_TOKEN_TYPE_WORDS = {
    "int", "char", "float", "double", "void", "short", "long", "unsigned",
    "signed", "const", "volatile", "size_t", "intptr_t", "uintptr_t",
}


class TypeMapper:
    def __init__(self, known_named: set[str]):
        self.known_named = set(known_named)
        self.unknown_bases: dict[str, set[str]] = {}

    def note_unknown(self, base: str, where: str) -> None:
        self.unknown_bases.setdefault(base, set()).add(where)

    # -- individual pieces -------------------------------------------------
    def base_to_odin(self, base: str) -> str:
        base = strip_qualifiers(base)
        if base.startswith("struct "):
            base = base[len("struct "):].strip()
        if base.startswith("enum "):
            base = base[len("enum "):].strip()
        base = re.sub(r"\s*\*\s*$", "", base)
        base = C_ALIAS_MAP.get(base, base)
        if base in BASIC_TYPES:
            return BASIC_TYPES[base]
        if base in SCALAR_ALIASES:
            return base
        if base in ("FILE", "ImFileHandle"):
            return "rawptr"
        if base.startswith("ImVector_"):
            return base
        if base.startswith("ImSmallStack_"):
            return base
        if base in self.known_named:
            return base
        self.note_unknown(base, "type")
        return base

    def pointer_to_odin(self, base: str, pointer_depth: int, const: bool) -> str:
        clean = strip_qualifiers(base)
        if clean.startswith("struct "):
            clean = clean[7:].strip()
        if clean.startswith("enum "):
            clean = clean[5:].strip()
        if clean in ("char",):
            if pointer_depth >= 2:
                return "[^]cstring" if const else "^[^]u8"
            return "cstring" if const else "[^]u8"
        if clean in ("unsigned char", "signed char"):
            if pointer_depth >= 2:
                return "^[^]u8"
            return "[^]u8"
        clean = C_ALIAS_MAP.get(clean, clean)
        if clean == "void":
            if pointer_depth == 1:
                return "rawptr"
            return "^" * (pointer_depth - 1) + "rawptr"
        if clean in BASIC_TYPES:
            mapped = BASIC_TYPES[clean]
            if pointer_depth == 1:
                # A single pointer to a scalar is most useful as ^T
                return "^" + mapped
            return "^" * pointer_depth + mapped
        named = self.base_to_odin(clean)
        return "^" * pointer_depth + named

    # -- main entry points -------------------------------------------------
    def type_to_odin(self, c_type: str) -> str:
        original = c_type
        c_type = c_type.strip().rstrip(";").strip()
        if not c_type:
            return "void"

        # Function pointer (possibly wrapped in a typedef name is handled
        # outside of this function).
        match = _FUNC_PTR_RE.match(c_type)
        if match:
            ret, _, args = match.groups()
            return self.proc_type_to_odin(ret, args)

        # Array parameter: C decays it to a pointer.
        match = _ARRAY_SUFFIX_RE.match(c_type)
        if match:
            element, dims = match.groups()
            element_odin = self.type_to_odin(element)
            return "[^]" * dims.count("[") + element_odin

        const = "const" in c_type.split("*")[0] or bool(re.search(r"\*\s*const", c_type))
        cleaned = strip_qualifiers(c_type)
        pointer_depth = 0
        while cleaned.endswith("*"):
            pointer_depth += 1
            cleaned = cleaned[:-1].rstrip()
        cleaned = strip_qualifiers(cleaned)

        if pointer_depth == 0:
            return self.base_to_odin(cleaned)

        return self.pointer_to_odin(cleaned, pointer_depth, const)

    def proc_type_to_odin(self, ret_c: str, args_c: str) -> str:
        args = split_top_level(args_c)
        rendered = []
        for index, arg in enumerate(args):
            arg = arg.strip()
            if arg in ("", "void"):
                continue
            name, arg_type = self.split_arg_name(arg, index)
            rendered.append(f"{name}: {self.type_to_odin(arg_type)}")
        ret = self.type_to_odin(ret_c)
        suffix = f" -> {ret}" if ret != "void" else ""
        return f'proc "c" ({", ".join(rendered)}){suffix}'

    def split_arg_name(self, arg: str, index: int) -> tuple[str, str]:
        """Split a C argument declaration into (name, type).

        Callback declarations are the only place where names are parsed from a
        C string; the public functions use the names supplied by cimgui's JSON.
        """
        arg = arg.strip()
        match = _NAME_RE.match(arg)
        if match:
            type_part, name, dims = match.groups()
            if name not in _LAST_TOKEN_TYPE_WORDS and type_part.strip():
                return sanitize_identifier(name), (type_part + dims).strip()
        return f"arg{index}", arg


def sanitize_identifier(name: str) -> str:
    name = name.strip()
    if not name:
        return name
    if name in ODIN_KEYWORDS or name == "_":
        return "arg_" + name
    return name


# ---------------------------------------------------------------------------
# Load cimgui metadata
# ---------------------------------------------------------------------------

cimgui_out = CIMGUI / "generator" / "output"
defs = json.loads((cimgui_out / "definitions.json").read_text())
sa = json.loads((cimgui_out / "structs_and_enums.json").read_text())
typedefs = json.loads((cimgui_out / "typedefs_dict.json").read_text())
locations = sa["locations"]
structs_json: dict[str, list[dict]] = sa["structs"]
enums_json: dict[str, list[dict]] = sa["enums"]

# cimgui's JSON does not record C bit-field widths.  Parse them from the
# generated header; ImFontGlyph is the only public struct affected.
def parse_header_bitfields() -> dict[str, list[dict]]:
    header = (CIMGUI / "cimgui.h").read_text().splitlines()
    bitfield_re = re.compile(
        r"^\s*([A-Za-z_][\w\s]*?)\s+([A-Za-z_]\w*)\s*:\s*(\d+)\s*;"
    )
    result: dict[str, list[dict]] = {}
    index = 0
    while index < len(header):
        match = re.match(r"^struct ([A-Za-z_]\w*)\s*$", header[index])
        if match and index + 1 < len(header) and header[index + 1].strip() == "{":
            name = match.group(1)
            index += 2
            body = []
            while index < len(header) and header[index].strip() != "};":
                body.append(header[index])
                index += 1
            fields = []
            for line in body:
                bit = bitfield_re.match(line)
                if bit:
                    fields.append({
                        "name": bit.group(2),
                        "type": bit.group(1).strip(),
                        "width": int(bit.group(3)),
                    })
            if fields:
                result[name] = fields
        index += 1
    return result


HEADER_BITFIELDS = parse_header_bitfields()

# Dear ImGui version, used for the generated comment and a couple of constants.
_imgui_h = (CIMGUI / "imgui" / "imgui.h").read_text()
_version_match = re.search(r'#define IMGUI_VERSION\s+"([^"]+)"', _imgui_h)
_version_num_match = re.search(r"#define IMGUI_VERSION_NUM\s+(\d+)", _imgui_h)
IMGUI_VERSION = _version_match.group(1) if _version_match else "1.93.0"
IMGUI_VERSION_NUM = int(_version_num_match.group(1)) if _version_num_match else 19300


def is_public_location(name: str) -> bool:
    return locations.get(name, "").startswith("imgui:")


public_structs = [name for name in structs_json if is_public_location(name)]
public_enums = [name for name in enums_json if is_public_location(name)]


# ---------------------------------------------------------------------------
# Build the public function list
# ---------------------------------------------------------------------------

class Func:
    def __init__(self, name: str, ret: str, args: list[dict], meta: dict):
        self.name = name
        self.ret = ret
        self.args = args
        self.meta = meta


public_functions: list[Func] = []
for key, overloads in defs.items():
    for meta in overloads:
        if not meta.get("location", "").startswith("imgui:"):
            continue
        if meta.get("templated") or meta.get("isvararg"):
            continue
        if any("va_list" in arg.get("type", "") for arg in meta.get("argsT", [])):
            continue
        name = meta.get("ov_cimguiname") or key
        ret = meta.get("ret")
        if ret is None:
            if not meta.get("constructor"):
                raise SystemExit(f"missing return type for {name}")
            ret = meta["stname"] + "*"
        public_functions.append(Func(name, ret, meta.get("argsT", []), meta))

public_functions.sort(key=lambda f: f.name)


# ---------------------------------------------------------------------------
# Determine the structs that have to be emitted
# ---------------------------------------------------------------------------

MAX_DEPTH = 64
structs_to_emit: "OrderedDict[str, list[dict]]" = OrderedDict()
vector_types: "OrderedDict[str, str]" = OrderedDict()
opaque_types: set[str] = set()

SPECIAL_STRUCTS = {
    # ImSmallStack<ImDrawFlags, 3> is not present in structs_and_enums.json
    # because cimgui emits template instantiations as plain typedefs.
    "ImSmallStack__ImDrawFlags__3": [
        {"name": "LocalData[3]", "type": "ImDrawFlags", "size": 3},
        {"name": "Size", "type": "ImU16"},
    ],
}


def base_struct_name(c_type: str) -> str | None:
    """Return the named struct type if ``c_type`` is used by value."""
    c_type = c_type.strip().rstrip(";")
    if "(" in c_type:
        return None
    if "*" in c_type:
        return None
    c_type = re.sub(r"((?:\[\s*\d*\s*\])+)$", "", c_type).strip()
    c_type = strip_qualifiers(c_type)
    if c_type.startswith("struct "):
        c_type = c_type[7:].strip()
    if c_type in structs_json or c_type in SPECIAL_STRUCTS:
        return c_type
    return None


def add_struct(name: str, stack: tuple[str, ...] = ()) -> None:
    if name in structs_to_emit or name in opaque_types:
        return
    if name in stack or len(stack) > MAX_DEPTH:
        raise SystemExit(f"recursive struct embedding: {stack + (name,)}")
    fields = structs_json.get(name) or SPECIAL_STRUCTS.get(name)
    if fields is None:
        raise SystemExit(f"unknown struct {name}")
    structs_to_emit[name] = fields
    for field in fields:
        field_type = field["type"]
        if field_type.startswith("union "):
            continue
        vector_field = field_type.replace("*", " ").strip() if "ImVector_" in field_type else ""
        if vector_field.startswith("ImVector_"):
            vector_name = vector_field.split()[0]
            element = field.get("template_type")
            if element is None:
                m = re.match(r"ImVector_(?:Im)?(.*?)(?:Ptr)?$", vector_name)
                if not m:
                    raise SystemExit(f"cannot infer vector element for {field}")
                element = m.group(1)
                if vector_name.endswith("Ptr"):
                    element += "*"
            vector_types.setdefault(vector_name, element)
            element_base = base_struct_name(element) if "*" not in element else None
            if element_base:
                add_struct(element_base, stack + (name,))
            continue
        nested = base_struct_name(field_type)
        if nested:
            add_struct(nested, stack + (name,))


for struct_name in public_structs:
    add_struct(struct_name)

# Collect by-value structs used in public function signatures as well.
for func in public_functions:
    for c_type in [func.ret] + [arg["type"] for arg in func.args]:
        nested = base_struct_name(c_type)
        if nested:
            add_struct(nested)


# ---------------------------------------------------------------------------
# Collect named types (and opaque types)
# ---------------------------------------------------------------------------

public_enum_type_names = {}
for enum_key in public_enums:
    type_name = enum_key[:-1] if enum_key.endswith("_") else enum_key
    public_enum_type_names[enum_key] = type_name

callback_types_needed: dict[str, str] = {}
for cb_name in CALLBACK_NAMES:
    definition = typedefs.get(cb_name)
    if definition is None:
        raise SystemExit(f"callback type {cb_name} not found in typedefs_dict.json")
    match = _FUNC_PTR_RE.match(definition.strip().rstrip(";"))
    if not match:
        raise SystemExit(f"cannot parse callback typedef {cb_name}: {definition}")
    ret, _, args = match.groups()
    callback_types_needed[cb_name] = (ret, args)

known_named = set(BASIC_TYPES) | set(SCALAR_ALIASES) | set(public_enum_type_names.values())
known_named |= set(structs_to_emit) | set(vector_types) | set(SPECIAL_STRUCTS)
known_named |= set(CALLBACK_NAMES)
known_named.add("ImGuiKeyChord")

mapper = TypeMapper(known_named)

# Determine opaque declarations: named C types that only ever appear behind a
# pointer and that we do not emit as a struct ourselves.
def candidate_named_bases(c_type: str) -> set[str]:
    c_type = c_type.strip().rstrip(";").strip()
    match = _FUNC_PTR_RE.match(c_type)
    if match:
        ret, _, args = match.groups()
        found = candidate_named_bases(ret)
        for arg in split_top_level(args):
            arg = arg.strip()
            if not arg:
                continue
            _, arg_type = mapper.split_arg_name(arg, 0)
            found |= candidate_named_bases(arg_type)
        return found
    match = _ARRAY_SUFFIX_RE.match(c_type)
    if match:
        return candidate_named_bases(match.group(1))
    head = strip_qualifiers(c_type).split("*")[0]
    head = strip_qualifiers(head)
    head = C_ALIAS_MAP.get(head, head)
    if re.fullmatch(r"[A-Za-z_]\w*", head or ""):
        return {head}
    return set()


def note_pointer_only(c_type: str) -> None:
    for head in candidate_named_bases(c_type):
        if head in BASIC_TYPES or head in SCALAR_ALIASES or head in CALLBACK_NAMES:
            continue
        if head.startswith("ImVector_") or head.startswith("ImSmallStack_"):
            continue
        if head in known_named:
            continue
        # A type used by value is already emitted (add_struct took care of it).
        if head in structs_json and head in structs_to_emit:
            continue
        if head in vector_types:
            continue
        opaque_types.add(head)
        mapper.known_named.add(head)


for name, fields in structs_to_emit.items():
    for field in fields:
        if field["type"].startswith("union "):
            continue
        note_pointer_only(field["type"])

for func in public_functions:
    note_pointer_only(func.ret)
    for arg in func.args:
        note_pointer_only(arg["type"])

# Vector elements are stored behind a pointer, so an opaque declaration is
# enough for element types we do not emit.
for vector_name, element_c in vector_types.items():
    for head in candidate_named_bases(element_c):
        if head in BASIC_TYPES or head in SCALAR_ALIASES:
            continue
        if head in known_named or head in structs_to_emit:
            continue
        opaque_types.add(head)
        mapper.known_named.add(head)

# Vector element types are rendered only after the opaque set is known.
vector_elements_odin: dict[str, str] = {}
for vector_name, element_c in vector_types.items():
    vector_elements_odin[vector_name] = mapper.type_to_odin(element_c)


# ---------------------------------------------------------------------------
# Emit Odin
# ---------------------------------------------------------------------------

lines: list[str] = []
add = lines.append

add("// Code generated by tools/gen_bindings.py; DO NOT EDIT.")
add("//")
add(f"// Odin bindings for cimgui (Dear ImGui {IMGUI_VERSION}).")
add("// Only the public Dear ImGui API is bound.")
add("")
add("package cimgui")
add("")
add("when ODIN_OS == .Darwin {")
add('\tforeign import cimgui {')
add('\t\t"libcimgui.a",')
add('\t\t"system:c++",')
add('\t}')
add("} else when ODIN_OS == .Linux {")
add('\tforeign import cimgui {')
add('\t\t"libcimgui.a",')
add('\t\t"system:stdc++",')
add('\t}')
add("} else {")
add('\tforeign import cimgui {')
add('\t\t"libcimgui.a",')
add('\t}')
add("}")
add("")

# Scalar aliases ------------------------------------------------------------
add("// ---------------------------------------------------------------------------")
add("// Scalar typedefs")
add("// ---------------------------------------------------------------------------")
add("")
for name, odin in SCALAR_ALIASES.items():
    add(f"{name} :: {odin}")
add("")

# Opaque structs ------------------------------------------------------------
if opaque_types:
    add("// Opaque C structs that only ever appear behind a pointer.")
    for name in sorted(opaque_types):
        add(f"{name} :: struct {{}}")
    add("")

# Enums ---------------------------------------------------------------------
add("// ---------------------------------------------------------------------------")
add("// Enumerations and flags")
add("// ---------------------------------------------------------------------------")
add("")
for enum_key, constants in enums_json.items():
    if not is_public_location(enum_key):
        continue
    type_name = public_enum_type_names[enum_key]
    add(f"{type_name} :: distinct i32")
    for constant in constants:
        value = constant["calc_value"]
        add(f"{constant['name']} :: {type_name}({value})")
    add("")

# Special integer typedefs that are not plain aliases.
add("ImGuiKeyChord :: distinct i32")
add("")
add(f'IMGUI_VERSION :: "{IMGUI_VERSION}"')
add(f"IMGUI_VERSION_NUM :: {IMGUI_VERSION_NUM}")
add("ImTextureID_Invalid :: ImTextureID(0)")
add("")

# Callback types ------------------------------------------------------------
add("// ---------------------------------------------------------------------------")
add("// Callback types")
add("// ---------------------------------------------------------------------------")
add("")
for cb_name in sorted(callback_types_needed):
    ret, args = callback_types_needed[cb_name]
    proc_type = mapper.proc_type_to_odin(ret, args)
    add(f"{cb_name} :: #type {proc_type}")
add("")

# Vectors -------------------------------------------------------------------
add("// ---------------------------------------------------------------------------")
add("// ImVector<T> instantiations")
add("// ---------------------------------------------------------------------------")
add("")
for vector_name in vector_types:
    element = vector_elements_odin[vector_name]
    add(f"{vector_name} :: struct {{")
    add("\tSize: i32,")
    add("\tCapacity: i32,")
    add(f"\tData: [^]{element},")
    add("}")
    add("")

# Structs -------------------------------------------------------------------
add("// ---------------------------------------------------------------------------")
add("// Structures")
add("// ---------------------------------------------------------------------------")
add("")
for struct_name, fields in structs_to_emit.items():
    add(f"{struct_name} :: struct {{")
    bitfield_fields = HEADER_BITFIELDS.get(struct_name, [])
    bitfield_by_name = {bf["name"]: bf for bf in bitfield_fields}
    bitfield_group = 0
    field_index = 0
    while field_index < len(fields):
        field = fields[field_index]
        field_name = field["name"]
        field_type = field["type"]

        if field_name in bitfield_by_name:
            group = []
            while field_index < len(fields) and fields[field_index]["name"] in bitfield_by_name:
                group.append(bitfield_by_name[fields[field_index]["name"]])
                field_index += 1
            base_c = group[0]["type"]
            if base_c in ("bool", "_Bool"):
                storage = "u8"
                storage_bits = 8
            elif base_c == "int" or base_c == "signed int":
                storage = "i32"
                storage_bits = 32
            else:
                storage = "u32"
                storage_bits = 32
            total_bits = sum(bf["width"] for bf in group)
            if total_bits > storage_bits:
                raise SystemExit(
                    f"{struct_name}: bit-field group needs {total_bits} bits "
                    f"but {storage} only offers {storage_bits}"
                )
            suffix = "" if bitfield_group == 0 else str(bitfield_group)
            add(f"\tusing _bits{suffix}: bit_field {storage} {{")
            for bf in group:
                if base_c in ("bool", "_Bool"):
                    entry_type = "bool"
                elif base_c == "int" or base_c == "signed int":
                    entry_type = "i32"
                else:
                    entry_type = "u32"
                add(f"\t\t{bf['name']}: {entry_type} | {bf['width']},")
            add("\t},")
            bitfield_group += 1
            continue

        if field_type.startswith("union "):
            # ImGuiStoragePair is the only public struct with an anonymous
            # union.  Keep the same layout and expose the members through a
            # `using` field.
            add("\tusing _anon: struct #raw_union {")
            union_body = field_type[len("union "):].strip().strip("{}").strip()
            for part in union_body.split(";"):
                part = part.strip().rstrip(";").strip()
                if not part:
                    continue
                m = _NAME_RE.match(part)
                if not m:
                    raise SystemExit(f"cannot parse union member {part!r}")
                part_type, part_name, dims = m.groups()
                add(f"\t\t{part_name}: {mapper.type_to_odin(part_type + dims)},")
            add("\t},")
            field_index += 1
            continue

        if field_name.endswith("]") and "size" in field:
            field_name = re.sub(r"\[[^\]]*\]$", "", field_name).strip()
            odin_type = mapper.type_to_odin(field_type)
            odin_type = f"[{field['size']}]{odin_type}"
        else:
            odin_type = mapper.type_to_odin(field_type)

        field_name = sanitize_identifier(field_name)
        add(f"\t{field_name}: {odin_type},")
        field_index += 1
    add("}")
    add("")

# Write the body before the foreign block so that type errors are reported
# first; the foreign block is appended below.

# Functions -----------------------------------------------------------------
add("@(default_calling_convention=\"c\")")
add("foreign cimgui {")
for func in public_functions:
    params = []
    seen_names: set[str] = set()
    for index, arg in enumerate(func.args):
        arg_name = arg.get("name") or f"arg{index}"
        arg_name = sanitize_identifier(arg_name)
        if arg_name in seen_names or not arg_name:
            base_name = arg_name or f"arg{index}"
            suffix = 2
            while f"{base_name}_{suffix}" in seen_names:
                suffix += 1
            arg_name = f"{base_name}_{suffix}"
        seen_names.add(arg_name)
        arg_type = mapper.type_to_odin(arg["type"])
        params.append(f"{arg_name}: {arg_type}")
    ret = mapper.type_to_odin(func.ret)
    arrow = "" if ret == "void" else f" -> {ret}"
    add(f"\t{func.name} :: proc({', '.join(params)}){arrow} ---")
add("}")

if mapper.unknown_bases:
    print("Unresolved base types:", file=sys.stderr)
    for base, where in sorted(mapper.unknown_bases.items()):
        print(f"  {base}: {sorted(where)[:5]}", file=sys.stderr)
    raise SystemExit(1)

OUTPUT.parent.mkdir(parents=True, exist_ok=True)
OUTPUT.write_text("\n".join(lines) + "\n")
print(f"wrote {OUTPUT}: {len(lines)} lines, {len(public_functions)} functions, "
      f"{len(structs_to_emit)} structs, {len(vector_types)} vectors, "
      f"{len(public_enums)} enums")
