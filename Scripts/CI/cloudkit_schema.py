"""Model-derived CloudKit schema, with conservative handling of existing exports.

Mapping: https://developer.apple.com/documentation/coredata/reading-cloudkit-records-for-core-data
This supports the constructs used by NetUtils. New, unsupported model constructs
fail explicitly rather than guessing how Apple's mirroring delegate encodes them.
"""

from dataclasses import dataclass, field
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
CONTRACT_PATH = ROOT / "Configuration/CloudKitCredits.json"
BASELINE_PATH = ROOT / "Configuration/CloudKitProduction.ckdb"
CORE_DATA_PATH = ROOT / "Configuration/CloudKitCoreData.json"
IDENTIFIER = r'"[A-Za-z_][A-Za-z_0-9]*"|[A-Za-z_][A-Za-z_0-9]*'
ATTRIBUTE_TYPES = {
    "Integer 16": "INT64", "Integer 32": "INT64", "Integer 64": "INT64",
    "Boolean": "INT64", "Double": "DOUBLE", "Float": "DOUBLE",
    "String": "STRING", "UUID": "STRING", "URI": "STRING",
    "Date": "TIMESTAMP", "Binary": "BYTES",
}
SYSTEM_FIELDS = {
    "___createTime": "TIMESTAMP", "___createdBy": "REFERENCE", "___etag": "STRING",
    "___modTime": "TIMESTAMP", "___modifiedBy": "REFERENCE", "___recordID": "REFERENCE",
}
INDEXES = {"QUERYABLE", "SEARCHABLE", "SORTABLE"}


@dataclass(eq=True)
class Field:
    type: str
    indexes: frozenset = frozenset()


@dataclass(eq=True)
class Record:
    fields: dict = field(default_factory=dict)
    grants: set = field(default_factory=set)


def without_comments(text):
    return re.sub(r'("(?:[^"\\]|\\.)*")|//[^\n]*|--[^\n]*|/\*[\s\S]*?\*/',
                  lambda match: match[1] or " ", text)


def parse_schema(text):
    """Parse the supported export grammar completely; never discard unknown syntax."""
    text = without_comments(text)
    header = re.match(r"\s*DEFINE\s+SCHEMA\b", text)
    if not header:
        raise ValueError("Expected a CloudKit schema export beginning with DEFINE SCHEMA")
    remaining = text[header.end():]
    records = {}
    while remaining.strip():
        match = re.match(rf"\s*RECORD\s+TYPE\s+({IDENTIFIER})\s*\(([^()]*)\)\s*;", remaining)
        if not match:
            raise ValueError("Unsupported CloudKit export syntax; refresh/review the schema tooling before deploying")
        name = match[1].strip('"')
        if name in records:
            raise ValueError(f"Duplicate record type: {name}")
        record = Record()
        for declaration in match[2].split(","):
            grant = re.fullmatch(rf"\s*GRANT\s+(READ|WRITE|CREATE)\s+TO\s+({IDENTIFIER})\s*", declaration)
            if grant:
                record.grants.add((grant[1], grant[2].strip('"')))
                continue
            item = re.fullmatch(rf"\s*({IDENTIFIER})\s+((?:ENCRYPTED\s+)?(?:LIST\s*<\s*[A-Z0-9]+\s*>|[A-Z0-9]+))((?:\s+[A-Z]+)*)\s*", declaration)
            if not item:
                raise ValueError(f"Unsupported declaration in {name}")
            field_name = item[1].strip('"')
            field_type = re.sub(r"\s*([<>])\s*", r"\1", item[2])
            indexes = frozenset(item[3].split())
            if not indexes <= INDEXES:
                raise ValueError(f"Unsupported field options: {name}.{field_name}")
            if field_name in record.fields:
                raise ValueError(f"Duplicate field: {name}.{field_name}")
            record.fields[field_name] = Field(field_type, indexes)
        # Apple fills these in for imported record definitions.
        for field_name, field_type in SYSTEM_FIELDS.items():
            record.fields.setdefault(field_name, Field(field_type))
        records[name] = record
        remaining = remaining[match.end():]
    return records


def render_schema(records):
    lines = ["DEFINE SCHEMA", ""]
    for name, record in sorted(records.items()):
        declarations = []
        for key, value in sorted(record.fields.items()):
            suffix = "".join(" " + index for index in sorted(value.indexes))
            declarations.append(f'        "{key}" {value.type}{suffix}')
        declarations.extend(f'        GRANT {access} TO "{role}"' for access, role in sorted(record.grants))
        lines.extend([f'    RECORD TYPE "{name}" (', ",\n".join(declarations), "    );", ""])
    return "\n".join(lines)


def model_paths(root=ROOT):
    """Read Xcode's current versions, including newly added app models."""
    project = (root / "ec3730.xcodeproj/project.xcproj").read_text()
    project = re.sub(r'("(?:[^"\\]|\\.)*")|,(?=\s*[}\]])', lambda m: m[1] or "", project)
    models = []

    def visit(node, parent):
        path = parent / node.get("path", "")
        if str(node.get("path", "")).endswith(".xcdatamodeld"):
            if "ec3730/compile-sources" not in node.get("target-membership", []):
                return
            current = node.get("current-version")
            if not current or Path(current).name != current:
                raise ValueError(f"Missing/invalid current model version: {path}")
            models.append(path / current / "contents")
            return
        for child in node.get("children", []):
            visit(child, path)

    for node in json.loads(project)["files"]:
        visit(node, root)
    discovered = {path.parent.parent for path in models}
    if discovered != set((root / "ec3730").rglob("*.xcdatamodeld")) or not models:
        raise ValueError("Every app Core Data model must have a registered current version in the schema inventory")
    return sorted(models)


def identifier(name):
    if not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", name or ""):
        raise ValueError(f"Unsupported model identifier: {name!r}")
    return name


def core_data_contract(root=ROOT):
    records, models = {}, {}
    for path in model_paths(root):
        model = ET.parse(path).getroot()
        if model.findall("configuration"):
            raise ValueError(f"Model configurations need an explicit store mapping: {path}")
        entities = {identifier(e.get("name")): e for e in model.findall("entity")}
        if len(entities) != len(model.findall("entity")):
            raise ValueError(f"Duplicate entities: {path}")
        model_name = path.parent.parent.stem
        if model_name in models:
            raise ValueError(f"Duplicate bundled model name: {model_name}")
        models[model_name] = sorted(entities)
        for name, entity in entities.items():
            if entity.get("parentEntity") or entity.get("renamingIdentifier") or entity.findall("uniquenessConstraints"):
                raise ValueError(f"Inheritance, renaming, or uniqueness constraints need explicit support: {name}")
            record_name = "CD_" + name
            if record_name in records:
                raise ValueError(f"Overlapping record types across models: {record_name}")
            fields = {"CD_entityName": "STRING"}

            def add(key, value):
                if key in fields:
                    raise ValueError(f"Generated field collision: {record_name}.{key}")
                fields[key] = value

            for prop in entity:
                if prop.tag not in {"attribute", "relationship"}:
                    raise ValueError(f"Unsupported entity construct: {name}.{prop.tag}")
                if prop.get("transient") == "YES":
                    continue
                key = "CD_" + identifier(prop.get("name"))
                if (prop.get("renamingIdentifier") or prop.get("allowsCloudEncryption") == "YES"
                        or prop.get("derived") == "YES" or prop.get("derivationExpression")):
                    raise ValueError(f"Renamed, encrypted, or derived properties need explicit support: {name}.{key}")
                if prop.tag == "attribute":
                    kind = prop.get("attributeType")
                    if kind not in ATTRIBUTE_TYPES:
                        raise ValueError(f"Unsupported attribute type {kind}: {name}.{key}")
                    if prop.get("optional") != "YES" and "defaultValueString" not in prop.attrib:
                        raise ValueError(f"CloudKit attributes require optional or default values: {name}.{key}")
                    add(key, ATTRIBUTE_TYPES[kind])
                    if kind in {"String", "Binary"}:
                        add(key + "_ckAsset", "ASSET")
                else:
                    destination = entities.get(prop.get("destinationEntity"))
                    inverse = None if destination is None else next((r for r in destination.findall("relationship") if r.get("name") == prop.get("inverseName")), None)
                    if (prop.get("optional") != "YES" or prop.get("ordered") == "YES" or inverse is None
                            or inverse.get("destinationEntity") != name or inverse.get("inverseName") != prop.get("name")):
                        raise ValueError(f"CloudKit relationships require an optional, unordered inverse: {name}.{key}")
                    if prop.get("toMany") == "YES":
                        if inverse.get("toMany") == "YES":
                            raise ValueError(f"Many-to-many relationships need CDMR support: {name}.{key}")
                    else:
                        add(key, "STRING")
            records[record_name] = dict(sorted(fields.items()))
    return {"models": models, "recordTypes": dict(sorted(records.items()))}


def full_contract(root=ROOT):
    contract = json.loads((root / "Configuration/CloudKitCredits.json").read_text())
    core_data = core_data_contract(root)
    if set(contract["recordTypes"]) & set(core_data["recordTypes"]):
        raise ValueError("Core Data and credit record types overlap")
    contract["recordTypes"].update(core_data["recordTypes"])
    return contract


def desired_schema(root=ROOT):
    records = parse_schema((root / "Configuration/CloudKitProduction.ckdb").read_text())
    for name, fields in full_contract(root)["recordTypes"].items():
        record = records.setdefault(name, Record(
            fields={key: Field(value) for key, value in SYSTEM_FIELDS.items()},
            grants={("WRITE", "_creator"), ("CREATE", "_icloud")},
        ))
        for key, kind in fields.items():
            existing = record.fields.get(key)
            if existing and existing.type != kind:
                raise ValueError(f"Incompatible field type: {name}.{key}: {existing.type} -> {kind}")
            if not existing:
                indexes = frozenset()
                if name.startswith("CD_") and kind != "ASSET":
                    indexes = frozenset({"QUERYABLE", "SORTABLE"} | ({"SEARCHABLE"} if kind == "STRING" else set()))
                record.fields[key] = Field(kind, indexes)
    return records


def preservation_problems(existing, desired):
    """Detect drift and any would-be loss, including indexes and permissions."""
    problems = []
    for name, record in existing.items():
        target = desired.get(name)
        if target is None:
            problems.append(f"Unplanned record type: {name}")
            continue
        if record.grants != target.grants:
            problems.append(f"Permission drift: {name}")
        for key, value in record.fields.items():
            other = target.fields.get(key)
            if other is None:
                problems.append(f"Unplanned field: {name}.{key}")
            elif value.type != other.type:
                problems.append(f"Incompatible field type: {name}.{key}")
            elif not value.indexes <= other.indexes:
                problems.append(f"Unplanned indexes: {name}.{key}")
    return problems


# Deployment policy consumed by the pinned apple-ci CloudKit tools.
USE_LIVE_BASELINE = False
