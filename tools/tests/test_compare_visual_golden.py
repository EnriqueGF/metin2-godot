import importlib.util
import json
import math
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "compare_visual_golden.py"
SPEC = importlib.util.spec_from_file_location("compare_visual_golden", MODULE_PATH)
assert SPEC and SPEC.loader
comparison = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = comparison
SPEC.loader.exec_module(comparison)


class VisualGoldenComparisonTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def save(self, name, size, color=(0, 0, 0), mode="RGB"):
        path = self.root / name
        Image.new(mode, size, color).save(path)
        return path

    @staticmethod
    def strict_thresholds(**overrides):
        values = {
            "pixel_tolerance": 0,
            "max_mae": 0,
            "max_rmse": 0,
            "max_changed_fraction": 0,
        }
        values.update(overrides)
        return comparison.Thresholds.from_mapping(values)

    def test_normalizes_different_sizes_and_alpha_to_same_rgb_viewport(self):
        reference = Image.new("RGBA", (2, 1), (255, 0, 0, 128))
        actual = Image.new("RGBA", (4, 2), (255, 0, 0, 128))
        normalized_reference, normalized_actual = comparison.normalize_pair(
            reference,
            actual,
            (8, 4),
            resize_mode="stretch",
            resample_name="nearest",
            background=(0, 0, 255),
        )

        self.assertEqual(normalized_reference.size, (8, 4))
        self.assertEqual(normalized_reference.mode, "RGB")
        self.assertEqual(list(normalized_reference.getdata()), list(normalized_actual.getdata()))
        self.assertEqual(normalized_reference.getpixel((0, 0)), (128, 0, 127))

    def test_metrics_use_rgb_channels_and_any_channel_pixel_tolerance(self):
        reference = Image.new("RGB", (2, 1), (0, 0, 0))
        actual = reference.copy()
        actual.putpixel((1, 0), (10, 20, 30))
        active = Image.new("L", (2, 1), 255)

        metrics = comparison.calculate_metrics(reference, actual, active, 15)

        self.assertEqual(metrics["compared_pixels"], 2)
        self.assertEqual(metrics["pixels_over_tolerance"], 1)
        self.assertEqual(metrics["fraction_over_tolerance"], 0.5)
        self.assertEqual(metrics["mae"], 10.0)
        self.assertTrue(math.isclose(metrics["rmse"], math.sqrt(1400 / 6), abs_tol=1e-6))
        self.assertEqual(metrics["max_channel_error"], 30)

    def test_regions_are_unioned_then_ignore_rectangles_are_excluded(self):
        regions = [
            comparison.Region("top_left", (0, 0, 2, 2)),
            comparison.Region("bottom_right", (2, 2, 2, 2)),
        ]
        active = comparison.build_active_mask(
            (4, 4),
            regions=regions,
            ignore_rects=[(3, 3, 1, 1)],
        )

        self.assertEqual(sum(1 for pixel in active.getdata() if pixel), 7)
        self.assertEqual(active.getpixel((0, 0)), 255)
        self.assertEqual(active.getpixel((1, 2)), 0)
        self.assertEqual(active.getpixel((3, 3)), 0)

    def test_image_masks_intersect_and_reject_implicit_resizing(self):
        mask_path = self.root / "mask.png"
        mask = Image.new("L", (2, 2), 0)
        mask.putpixel((1, 1), 255)
        mask.save(mask_path)

        active = comparison.build_active_mask(
            (2, 2), image_masks=[comparison.ImageMask(mask_path)]
        )
        self.assertEqual(list(active.getdata()), [0, 0, 0, 255])

        with self.assertRaisesRegex(comparison.VisualComparisonError, "no se redimensionan"):
            comparison.build_active_mask(
                (3, 3), image_masks=[comparison.ImageMask(mask_path)]
            )

    def test_missing_threshold_and_empty_active_mask_fail_closed(self):
        with self.assertRaisesRegex(comparison.VisualComparisonError, "faltan umbrales"):
            comparison.Thresholds.from_mapping({"pixel_tolerance": 1})

        reference = Image.new("RGB", (1, 1), (0, 0, 0))
        with self.assertRaisesRegex(comparison.VisualComparisonError, "ningún píxel"):
            comparison.calculate_metrics(
                reference,
                reference.copy(),
                Image.new("L", (1, 1), 0),
                0,
            )

    def test_compare_writes_diff_and_json_and_returns_failure(self):
        reference_path = self.save("reference.png", (2, 2))
        actual_path = self.save("actual.png", (2, 2))
        actual = Image.open(actual_path)
        actual.putpixel((1, 1), (255, 255, 255))
        actual.save(actual_path)
        diff_path = self.root / "output" / "diff.png"
        report_path = self.root / "output" / "report.json"

        report = comparison.compare_paths(
            scene_id="synthetic",
            reference_path=reference_path,
            actual_path=actual_path,
            target_size=(2, 2),
            thresholds=self.strict_thresholds(),
            diff_path=diff_path,
            report_path=report_path,
        )

        self.assertEqual(report["status"], "fail")
        self.assertEqual(report["overall"]["metrics"]["pixels_over_tolerance"], 1)
        self.assertTrue(diff_path.is_file())
        self.assertEqual(Image.open(diff_path).getpixel((1, 1)), (255, 255, 255))
        persisted = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(persisted["scene_id"], "synthetic")
        self.assertEqual(persisted["status"], "fail")

    def test_region_threshold_can_fail_scene_while_overall_metrics_pass(self):
        reference_path = self.save("reference.png", (2, 1))
        actual_path = self.save("actual.png", (2, 1))
        actual = Image.open(actual_path)
        actual.putpixel((1, 0), (10, 0, 0))
        actual.save(actual_path)
        overall_thresholds = self.strict_thresholds(
            max_mae=255,
            max_rmse=255,
            max_changed_fraction=1,
        )
        region_thresholds = self.strict_thresholds()

        report = comparison.compare_paths(
            scene_id="region_failure",
            reference_path=reference_path,
            actual_path=actual_path,
            target_size=(2, 1),
            thresholds=overall_thresholds,
            regions=[comparison.Region("changed", (1, 0, 1, 1), region_thresholds)],
        )

        self.assertEqual(report["status"], "fail")
        self.assertEqual(report["overall"]["status"], "pass")
        self.assertEqual(report["overall"]["failures"], [])
        self.assertEqual(report["regions"][0]["status"], "fail")
        self.assertIn("region changed:", report["failures"][0])

    def test_outputs_cannot_overwrite_each_other(self):
        reference_path = self.save("reference.png", (1, 1))
        actual_path = self.save("actual.png", (1, 1))
        output_path = self.root / "same-output"

        with self.assertRaisesRegex(comparison.VisualComparisonError, "mismo archivo"):
            comparison.compare_paths(
                scene_id="collision",
                reference_path=reference_path,
                actual_path=actual_path,
                target_size=(1, 1),
                thresholds=self.strict_thresholds(),
                diff_path=output_path,
                report_path=output_path,
            )

    def test_manifest_reports_pass_fail_and_missing_input_as_distinct_exit_codes(self):
        reference_path = self.save("reference.png", (2, 2))
        actual_path = self.save("actual.png", (2, 2))
        manifest_path = self.root / "manifest.json"
        manifest = {
            "schema_version": 1,
            "base_dir": ".",
            "defaults": {
                "viewport": [2, 2],
                "thresholds": {
                    "pixel_tolerance": 0,
                    "max_mae": 0,
                    "max_rmse": 0,
                    "max_changed_fraction": 0,
                },
            },
            "scenes": [
                {
                    "id": "fixture",
                    "reference": reference_path.name,
                    "actual": actual_path.name,
                }
            ],
        }
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

        code, aggregate = comparison.run_manifest(
            manifest_path,
            [],
            select_all=True,
            write_diffs=False,
            report_path=None,
            quiet=True,
        )
        self.assertEqual(code, 0)
        self.assertEqual(aggregate["summary"], {
            "selected": 1,
            "passed": 1,
            "failed": 0,
            "errors": 0,
        })

        actual = Image.open(actual_path)
        actual.putpixel((0, 0), (1, 0, 0))
        actual.save(actual_path)
        code, aggregate = comparison.run_manifest(
            manifest_path,
            ["fixture"],
            select_all=False,
            write_diffs=False,
            report_path=None,
            quiet=True,
        )
        self.assertEqual(code, 1)
        self.assertEqual(aggregate["summary"]["failed"], 1)

        actual_path.unlink()
        code, aggregate = comparison.run_manifest(
            manifest_path,
            [],
            select_all=True,
            write_diffs=False,
            report_path=None,
            quiet=True,
        )
        self.assertEqual(code, 2)
        self.assertEqual(aggregate["summary"]["errors"], 1)


if __name__ == "__main__":
    unittest.main()
