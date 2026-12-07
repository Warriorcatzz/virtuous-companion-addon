"""Build the shipped public recipe metadata; never read SavedVariables.

The pinned public upstream snapshot lives in data/forever-catalogue.json.
Its attribution and the root FOREVERDB-* notices accompany the generated Lua.
"""
from pathlib import Path
from datetime import datetime
import argparse
import json

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "data" / "forever-catalogue.json"
OUTPUT = ROOT / "RecipeCatalogue.lua"
FIELDS = {"id", "name", "itemName", "itemId", "profession", "category", "armorType", "slot", "description",
          "itemClassId", "itemSubclassId", "inventoryType", "quality", "requiredSkill"}
OBSERVED = ["name", "itemName", "category", "armorType", "slot", "description", "itemId", "itemClassId",
            "itemSubclassId", "inventoryType", "quality", "requiredSkill", "professionName"]
LABELS = {"armor": "Armor", "weapon": "Weapons", "consumable": "Consumables", "enchant": "Enchants",
          "materials": "Materials", "bags": "Bags", "other": "Other"}

ROOT_FIELDS = {"attribution", "catalogue", "manifest", "recipes"}
CATALOGUE_FIELDS = {"version", "build", "sourceUrl", "recipeCount", "coverage", "updatedAt"}
MANIFEST_FIELDS = {"sha256", "sourceHashes", "professionCounts", "sourceArchive", "sourcePage", "itemTable",
                   "subclassTable", "license", "credit", "coverageNote"}
NUMBER_FIELDS = {"id", "itemId", "itemClassId", "itemSubclassId", "inventoryType", "quality", "requiredSkill"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate_bundle(bundle):
    """Reject non-public fields before any source value enters generated Lua."""
    require(isinstance(bundle, dict) and set(bundle) == ROOT_FIELDS, "Unexpected catalogue root fields")
    metadata, rows, manifest = bundle["catalogue"], bundle["recipes"], bundle["manifest"]
    require(isinstance(bundle["attribution"], str) and bundle["attribution"].startswith("-- Data: ForeverDB.net"), "Missing upstream attribution")
    require("\n" not in bundle["attribution"] and "\r" not in bundle["attribution"], "Attribution must be one Lua comment")
    require(isinstance(metadata, dict) and set(metadata) == CATALOGUE_FIELDS, "Unexpected catalogue metadata fields")
    require(isinstance(manifest, dict) and set(manifest) == MANIFEST_FIELDS, "Unexpected catalogue manifest fields")
    require(isinstance(rows, list) and 0 < len(rows) <= 20000 and len(rows) == metadata["recipeCount"], "Recipe count does not match public snapshot")
    seen = set()
    for row in rows:
        require(isinstance(row, dict) and set(row) <= FIELDS, "Unexpected recipe fields; only public metadata may be bundled")
        require({"id", "name", "profession", "category"} <= set(row), "Required recipe metadata is missing")
        require(type(row["id"]) is int and row["id"] > 0 and isinstance(row["name"], str) and row["name"].strip(), "Invalid required recipe identity")
        profession = row["profession"]
        require(isinstance(profession, dict) and set(profession) == {"id", "name"}, "Unexpected profession fields")
        require(type(profession["id"]) is int and profession["id"] > 0 and isinstance(profession["name"], str) and profession["name"].strip(), "Invalid profession identity")
        for field, item in row.items():
            if item is None or field == "profession":
                continue
            if field in NUMBER_FIELDS:
                require(type(item) is int and item >= (1 if field in {"id", "itemId"} else 0), "Invalid public recipe number")
            else:
                require(isinstance(item, str), "Invalid public recipe text")
        require(row["category"] in LABELS, "Unknown recipe category")
        identity = (profession["id"], row["id"])
        require(identity not in seen, "Duplicate recipe identity")
        seen.add(identity)


def quoted(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))

def value(item):
    if isinstance(item, str):
        return quoted(item)
    if isinstance(item, dict):
        return "{" + ",".join(k + "=" + value(v) for k, v in item.items() if v is not None) + "}"
    return str(item)

def display_key(row):
    return ((row.get("itemName") or row["name"]).lower(), f'{row["profession"]["id"]}:{row["id"]}')


def render_catalogue(bundle):
    validate_bundle(bundle)
    metadata, rows = bundle["catalogue"], bundle["recipes"]
    epoch = int(datetime.fromisoformat(metadata["updatedAt"].replace("Z", "+00:00")).timestamp())
    seen = set()
    lines = [bundle["attribution"],
        "-- Generated from the pinned public catalogue in virtuous-bot/assets/professions/forever-catalogue.json.",
        "-- Public recipe metadata only. No guild member, character, crafter or account data.",
        "-- This older client snapshot supplies native spell-query candidates; it never proves absence.",
        "local _, Virtuous = ...", "local noCrafters = {}", "local recipes = {"]
    for original in sorted(rows, key=display_key):
        assert set(original) <= FIELDS, "Unexpected source fields must be reviewed before bundling"
        row = {k: v for k, v in original.items() if v is not None}
        assert set(row["profession"]) == {"id", "name"}
        key = f'{row["profession"]["id"]}:{row["id"]}'
        assert key not in seen
        seen.add(key)
        parts = [k + "=" + value(v) for k, v in row.items()]
        normalized = {"_key": key, "_sortName": display_key(row)[0], "_sortProfession": row["profession"]["name"].lower(),
            "_professionId": str(row["profession"]["id"]), "_category": row["category"].lower(),
            "_armorType": (row.get("armorType") or "").lower(), "_slot": (row.get("slot") or "").lower()}
        search = [row["name"], row.get("itemName") or "", str(row["id"]), str(row.get("itemId") or ""),
                  row["profession"]["name"], row["category"], LABELS[row["category"]], row.get("armorType") or "",
                  row.get("slot") or "", row.get("description") or ""]
        normalized["_search"] = " ".join(search).lower()
        parts += [k + "=" + quoted(v) for k, v in normalized.items()]
        parts += ["_skill=" + (str(row["requiredSkill"]) if "requiredSkill" in row else "math.huge"),
                  "crafters=noCrafters", "updatedAt=" + str(epoch)]
        observed = [k for k in OBSERVED if (row["profession"]["name"] if k == "professionName" else row.get(k)) not in (None, "")]
        parts += ["fieldTimes={" + ",".join(k + "=" + str(epoch) for k in observed) + "}",
                  "fieldRanks={" + ",".join(k + "=2" for k in observed) + "}"]
        lines.append("  {" + ",".join(parts) + "},")
    lines += ["}", "local indexed, candidates = {}, {}", "local values = { professions = {}, categories = {}, armorTypes = {}, slots = {} }",
        "local categoryLabels = " + value(LABELS),
        "for _, row in ipairs(recipes) do",
        "  indexed[row._key], candidates['r:' .. row._key] = row, row",
        "  values.professions[tostring(row.profession.id)] = row.profession.name",
        "  values.categories[row.category] = categoryLabels[row.category]",
        "  if row._armorType ~= '' then values.armorTypes[row._armorType] = row.armorType end",
        "  if row._slot ~= '' then values.slots[row._slot] = row.slot end", "end",
        "local catalogue = {" + ",".join(k + "=" + value(v) for k, v in metadata.items()) + ",updatedEpoch=" + str(epoch) + ",",
        "  sha256=" + quoted(bundle["manifest"]["sha256"]) + ",recipes=recipes,candidates=candidates,",
        "  browser={rows=recipes,indexed=indexed,values=values}}",
        "-- Callers treat these shared tables as immutable; mutable observations live in separate caches.",
        "function Virtuous:GetBundledProfessionCatalogue() return catalogue end", ""]
    return "\n".join(lines)

def build_catalogue(source=SOURCE, output=OUTPUT, check=False):
    source, output = Path(source), Path(output)
    bundle = json.loads(source.read_text(encoding="utf-8-sig"))
    rendered = render_catalogue(bundle)
    if check:
        require(output.exists() and output.read_text(encoding="utf-8") == rendered, "RecipeCatalogue.lua is stale; run scripts/build-recipe-catalogue.py")
        return
    # Git pins Lua files to LF. Preserve the existing working-tree convention
    # as well, so regeneration does not churn a Windows CRLF checkout.
    existing = output.read_bytes() if output.exists() else b""
    newline = "\r\n" if b"\r\n" in existing else "\n"
    output.write_bytes(rendered.replace("\n", newline).encode("utf-8"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--check", action="store_true", help="Verify the committed Lua matches the pinned public snapshot")
    args = parser.parse_args()
    try:
        build_catalogue(args.source, args.output, args.check)
    except (ValueError, KeyError) as error:
        parser.error(str(error))
    print("Verified public recipe catalogue" if args.check else f"Generated public recipe catalogue: {args.output}")


if __name__ == "__main__":
    main()
