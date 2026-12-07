"""Keep the shipped seed reproducible and limited to public recipe metadata."""
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("build_recipe_catalogue", ROOT / "scripts/build-recipe-catalogue.py")
generator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(generator)


class RecipeCatalogueTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bundle = json.loads(generator.SOURCE.read_text(encoding="utf-8-sig"))

    def test_committed_lua_reproduces_from_the_public_snapshot(self):
        self.assertEqual(len(self.bundle["recipes"]), 2494)
        self.assertEqual(generator.render_catalogue(self.bundle), generator.OUTPUT.read_text(encoding="utf-8"))
        generator.build_catalogue(check=True)

    def test_generator_is_portable_outside_the_repository_working_directory(self):
        self.assertEqual(generator.SOURCE, ROOT / "data/forever-catalogue.json")
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run([sys.executable, str(ROOT / "scripts/build-recipe-catalogue.py"), "--check"], cwd=directory, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_regeneration_preserves_exact_existing_working_tree_bytes(self):
        expected = generator.OUTPUT.read_bytes()
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "RecipeCatalogue.lua"
            output.write_bytes(expected)
            generator.build_catalogue(output=output)
            self.assertEqual(output.read_bytes(), expected)

    def test_lf_and_crlf_checkouts_generate_identically_without_line_churn(self):
        rendered = generator.render_catalogue(self.bundle)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "RecipeCatalogue.lua"
            for newline in ("\n", "\r\n"):
                with self.subTest(newline=repr(newline)):
                    expected = rendered.replace("\n", newline).encode("utf-8")
                    output.write_bytes(expected)
                    generator.build_catalogue(output=output)
                    self.assertEqual(output.read_bytes(), expected)
                    generator.build_catalogue(output=output, check=True)

    def test_private_recipe_and_character_fields_are_rejected(self):
        for field in ("crafters", "characterGuid", "discordName", "accountId", "professionScans"):
            with self.subTest(field=field):
                bundle = copy.deepcopy(self.bundle)
                bundle["recipes"][0][field] = "private data"
                with self.assertRaisesRegex(ValueError, "only public metadata"):
                    generator.render_catalogue(bundle)
        bundle = copy.deepcopy(self.bundle)
        bundle["recipes"][0]["profession"]["character"] = "private data"
        with self.assertRaisesRegex(ValueError, "Unexpected profession fields"):
            generator.render_catalogue(bundle)

    def test_private_root_or_metadata_fields_cannot_enter_the_output(self):
        for target in ("root", "catalogue", "manifest"):
            with self.subTest(target=target):
                bundle = copy.deepcopy(self.bundle)
                destination = bundle if target == "root" else bundle[target]
                destination["sessionToken"] = "private data"
                with self.assertRaisesRegex(ValueError, "Unexpected catalogue"):
                    generator.render_catalogue(bundle)

    def test_incomplete_or_duplicate_public_snapshots_are_rejected(self):
        bundle = copy.deepcopy(self.bundle)
        bundle["recipes"].pop()
        with self.assertRaisesRegex(ValueError, "Recipe count"):
            generator.render_catalogue(bundle)
        bundle = copy.deepcopy(self.bundle)
        bundle["recipes"][1] = bundle["recipes"][0]
        with self.assertRaisesRegex(ValueError, "Duplicate recipe identity"):
            generator.render_catalogue(bundle)

    def test_stale_generated_lua_fails_check_mode(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "RecipeCatalogue.lua"
            output.write_text("-- stale catalogue\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "stale"):
                generator.build_catalogue(output=output, check=True)


if __name__ == "__main__":
    unittest.main()
