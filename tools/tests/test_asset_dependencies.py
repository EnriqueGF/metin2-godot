import importlib.util
import sys
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "audit_city_asset_dependencies.py"
SPEC = importlib.util.spec_from_file_location("audit_city_asset_dependencies", MODULE_PATH)
assert SPEC and SPEC.loader
dependencies = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = dependencies
SPEC.loader.exec_module(dependencies)


class AssetDependencyTests(unittest.TestCase):
    def test_normalize_relative_and_global_dependencies(self):
        source = "ymir work/effect/background/gate.mse"
        self.assertEqual(
            dependencies.normalize_dependency(source, "spark.dds"),
            "ymir work/effect/background/spark.dds",
        )
        self.assertEqual(
            dependencies.normalize_dependency(source, r"D:\Ymir Work\shared\stone.dds"),
            "ymir work/shared/stone.dds",
        )

    def test_extract_mse_quoted_references(self):
        data = b'List TextureFiles { "a.dds" }\nMeshFileName "shape.mde"\n'
        self.assertEqual(
            dependencies.extract_quoted_references(data),
            ["a.dds", "shape.mde"],
        )

    def test_extract_mde_null_terminated_texture(self):
        data = b"EffectData\0D:\\Ymir Work\\effect\\stone.dds\0binary\x01"
        self.assertEqual(
            dependencies.extract_mde_texture_references(data),
            [r"D:\Ymir Work\effect\stone.dds"],
        )

    def test_extract_spt_runtime_textures_ignores_authoring_leaf_names(self):
        data = (
            b"__IdvSpt_02_\0TreeBark.tga\0TreeLeaves_1.tga\0"
            b"CompositeShadowMapB1.tga\0CompositeMapB1\0"
        )
        selected, ignored = dependencies.extract_spt_runtime_textures(data)
        self.assertEqual(
            selected,
            ["TreeBark.tga", "CompositeShadowMapB1.tga", "CompositeMapB1"],
        )
        self.assertEqual(ignored, ["TreeLeaves_1.tga"])


if __name__ == "__main__":
    unittest.main()
