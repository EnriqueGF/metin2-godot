#!/usr/bin/env python3
"""Compara capturas visuales contra goldens locales sin versionar sus imágenes.

La herramienta normaliza ambas imágenes a un viewport común, compone alpha
sobre un color estable y calcula MAE/RMSE en escala 0..255. Un píxel cuenta
como distinto cuando al menos uno de sus canales RGB supera ``pixel_tolerance``.

Las máscaras de imagen usan blanco/no-cero para incluir y negro/cero para
ignorar. Las regiones forman una unión de píxeles incluidos; los rectángulos
de exclusión y las máscaras se aplican después. Todo error de configuración,
input ausente o selección de cero píxeles falla de forma cerrada.

Ejemplos::

    python3 tools/compare_visual_golden.py compare ref.png actual.png \
      --viewport 1280x720 --pixel-tolerance 8 --max-mae 2 \
      --max-rmse 6 --max-changed-fraction 0.02

    python3 tools/compare_visual_golden.py manifest \
      config/visual-goldens.v1.json --all --write-diffs
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterable, Mapping, Sequence

try:
    import PIL
    from PIL import Image, ImageChops, ImageDraw, ImageOps
except ImportError as exc:  # pragma: no cover - depende del entorno del usuario
    raise SystemExit(
        "Pillow es necesario: instala el paquete 'Pillow' para usar este comparador."
    ) from exc


SCHEMA_VERSION = 1
RESAMPLING = {
    "nearest": Image.Resampling.NEAREST,
    "bilinear": Image.Resampling.BILINEAR,
    "bicubic": Image.Resampling.BICUBIC,
    "lanczos": Image.Resampling.LANCZOS,
}
RESIZE_MODES = {"stretch", "contain", "cover", "none"}
REQUIRED_THRESHOLD_KEYS = {
    "pixel_tolerance",
    "max_mae",
    "max_rmse",
    "max_changed_fraction",
}


class VisualComparisonError(RuntimeError):
    """Error de input o configuración que invalida una comparación."""


@dataclass(frozen=True)
class Thresholds:
    pixel_tolerance: float
    max_mae: float
    max_rmse: float
    max_changed_fraction: float
    max_changed_pixels: int | None = None
    min_compared_pixels: int = 1

    @classmethod
    def from_mapping(cls, value: Mapping[str, Any], context: str = "thresholds") -> "Thresholds":
        missing = sorted(REQUIRED_THRESHOLD_KEYS - set(value))
        if missing:
            raise VisualComparisonError(
                f"{context}: faltan umbrales obligatorios: {', '.join(missing)}"
            )
        try:
            result = cls(
                pixel_tolerance=float(value["pixel_tolerance"]),
                max_mae=float(value["max_mae"]),
                max_rmse=float(value["max_rmse"]),
                max_changed_fraction=float(value["max_changed_fraction"]),
                max_changed_pixels=(
                    int(value["max_changed_pixels"])
                    if value.get("max_changed_pixels") is not None
                    else None
                ),
                min_compared_pixels=int(value.get("min_compared_pixels", 1)),
            )
        except (TypeError, ValueError) as exc:
            raise VisualComparisonError(f"{context}: umbral no numérico") from exc

        for name in ("pixel_tolerance", "max_mae", "max_rmse"):
            number = getattr(result, name)
            if not math.isfinite(number) or not 0.0 <= number <= 255.0:
                raise VisualComparisonError(f"{context}.{name}: debe estar entre 0 y 255")
        if not math.isfinite(result.max_changed_fraction) or not 0.0 <= result.max_changed_fraction <= 1.0:
            raise VisualComparisonError(
                f"{context}.max_changed_fraction: debe estar entre 0 y 1"
            )
        if result.max_changed_pixels is not None and result.max_changed_pixels < 0:
            raise VisualComparisonError(f"{context}.max_changed_pixels: no puede ser negativo")
        if result.min_compared_pixels < 1:
            raise VisualComparisonError(f"{context}.min_compared_pixels: debe ser al menos 1")
        return result


@dataclass(frozen=True)
class Region:
    name: str
    rect: tuple[int, int, int, int]
    thresholds: Thresholds | None = None


@dataclass(frozen=True)
class ImageMask:
    path: Path
    invert: bool = False


def utc_now() -> str:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat()


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def parse_size(value: Any, context: str = "viewport") -> tuple[int, int]:
    if isinstance(value, str):
        parts = value.lower().split("x", 1)
    elif isinstance(value, Sequence) and not isinstance(value, (bytes, bytearray)):
        parts = list(value)
    else:
        parts = []
    if len(parts) != 2:
        raise VisualComparisonError(f"{context}: usa WIDTHxHEIGHT o [width, height]")
    try:
        width, height = int(parts[0]), int(parts[1])
    except (TypeError, ValueError) as exc:
        raise VisualComparisonError(f"{context}: dimensiones no enteras") from exc
    if width < 1 or height < 1:
        raise VisualComparisonError(f"{context}: las dimensiones deben ser positivas")
    return width, height


def parse_color(value: Any, context: str = "background") -> tuple[int, int, int]:
    if isinstance(value, str):
        text = value.strip().removeprefix("#")
        if len(text) == 6:
            try:
                return tuple(int(text[index : index + 2], 16) for index in (0, 2, 4))  # type: ignore[return-value]
            except ValueError:
                pass
    elif isinstance(value, Sequence) and len(value) == 3:
        try:
            color = tuple(int(channel) for channel in value)
        except (TypeError, ValueError):
            color = ()
        if len(color) == 3 and all(0 <= channel <= 255 for channel in color):
            return color  # type: ignore[return-value]
    raise VisualComparisonError(f"{context}: usa #RRGGBB o [r, g, b]")


def parse_rect(value: Any, context: str) -> tuple[int, int, int, int]:
    if isinstance(value, Mapping):
        value = value.get("rect")
    if not isinstance(value, Sequence) or isinstance(value, (str, bytes, bytearray)) or len(value) != 4:
        raise VisualComparisonError(f"{context}: el rectángulo debe ser [x, y, width, height]")
    try:
        x, y, width, height = (int(component) for component in value)
    except (TypeError, ValueError) as exc:
        raise VisualComparisonError(f"{context}: coordenadas no enteras") from exc
    if x < 0 or y < 0 or width < 1 or height < 1:
        raise VisualComparisonError(f"{context}: origen no negativo y tamaño positivo requeridos")
    return x, y, width, height


def validate_rect(rect: tuple[int, int, int, int], size: tuple[int, int], context: str) -> None:
    x, y, width, height = rect
    if x + width > size[0] or y + height > size[1]:
        raise VisualComparisonError(
            f"{context}: {rect} queda fuera del viewport {size[0]}x{size[1]}"
        )


def load_image(path: Path) -> Image.Image:
    if not path.is_file():
        raise VisualComparisonError(f"no existe la imagen: {path}")
    try:
        with Image.open(path) as source:
            source.load()
            return ImageOps.exif_transpose(source).copy()
    except (OSError, ValueError) as exc:
        raise VisualComparisonError(f"no se puede leer la imagen {path}: {exc}") from exc


def _resize_rgba(
    source: Image.Image,
    target_size: tuple[int, int],
    mode: str,
    resample: Image.Resampling,
) -> Image.Image:
    image = source.convert("RGBA")
    if mode == "none":
        if image.size != target_size:
            raise VisualComparisonError(
                f"resize_mode=none exige {target_size}, se recibió {image.size}"
            )
        return image
    if mode == "stretch":
        return image if image.size == target_size else image.resize(target_size, resample)

    source_width, source_height = image.size
    target_width, target_height = target_size
    scale = (
        min(target_width / source_width, target_height / source_height)
        if mode == "contain"
        else max(target_width / source_width, target_height / source_height)
    )
    resized_size = (
        max(1, round(source_width * scale)),
        max(1, round(source_height * scale)),
    )
    resized = image if resized_size == image.size else image.resize(resized_size, resample)
    if mode == "contain":
        canvas = Image.new("RGBA", target_size, (0, 0, 0, 0))
        position = (
            (target_width - resized.width) // 2,
            (target_height - resized.height) // 2,
        )
        canvas.alpha_composite(resized, position)
        return canvas

    left = (resized.width - target_width) // 2
    top = (resized.height - target_height) // 2
    return resized.crop((left, top, left + target_width, top + target_height))


def normalize_image(
    source: Image.Image,
    target_size: tuple[int, int],
    resize_mode: str = "stretch",
    resample_name: str = "lanczos",
    background: tuple[int, int, int] = (0, 0, 0),
) -> Image.Image:
    if resize_mode not in RESIZE_MODES:
        raise VisualComparisonError(
            f"resize_mode desconocido {resize_mode!r}; usa {', '.join(sorted(RESIZE_MODES))}"
        )
    if resample_name not in RESAMPLING:
        raise VisualComparisonError(
            f"resample desconocido {resample_name!r}; usa {', '.join(sorted(RESAMPLING))}"
        )
    rgba = _resize_rgba(source, target_size, resize_mode, RESAMPLING[resample_name])
    canvas = Image.new("RGBA", target_size, (*background, 255))
    canvas.alpha_composite(rgba)
    return canvas.convert("RGB")


def normalize_pair(
    reference: Image.Image,
    actual: Image.Image,
    target_size: tuple[int, int],
    resize_mode: str = "stretch",
    resample_name: str = "lanczos",
    background: tuple[int, int, int] = (0, 0, 0),
) -> tuple[Image.Image, Image.Image]:
    return (
        normalize_image(reference, target_size, resize_mode, resample_name, background),
        normalize_image(actual, target_size, resize_mode, resample_name, background),
    )


def _rect_box(rect: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    x, y, width, height = rect
    return x, y, x + width - 1, y + height - 1


def load_binary_mask(spec: ImageMask, size: tuple[int, int]) -> Image.Image:
    image = load_image(spec.path).convert("L")
    if image.size != size:
        raise VisualComparisonError(
            f"máscara {spec.path}: tamaño {image.size}, se esperaba {size}; "
            "las máscaras no se redimensionan para evitar ocultar errores"
        )
    binary = image.point(lambda pixel: 255 if pixel > 0 else 0, mode="L")
    return ImageOps.invert(binary) if spec.invert else binary


def build_active_mask(
    size: tuple[int, int],
    regions: Sequence[Region] = (),
    ignore_rects: Sequence[tuple[int, int, int, int]] = (),
    image_masks: Sequence[ImageMask] = (),
) -> Image.Image:
    active = Image.new("L", size, 0 if regions else 255)
    drawer = ImageDraw.Draw(active)
    for index, region in enumerate(regions):
        validate_rect(region.rect, size, f"regions[{index}] ({region.name})")
        drawer.rectangle(_rect_box(region.rect), fill=255)
    for index, rect in enumerate(ignore_rects):
        validate_rect(rect, size, f"ignore_rects[{index}]")
        drawer.rectangle(_rect_box(rect), fill=0)
    for spec in image_masks:
        active = ImageChops.multiply(active, load_binary_mask(spec, size))
    return active


def calculate_metrics(
    reference: Image.Image,
    actual: Image.Image,
    active_mask: Image.Image,
    pixel_tolerance: float,
) -> dict[str, int | float]:
    if reference.mode != "RGB" or actual.mode != "RGB":
        raise VisualComparisonError("calculate_metrics requiere imágenes RGB normalizadas")
    if reference.size != actual.size or reference.size != active_mask.size:
        raise VisualComparisonError("imagen reference, actual y máscara deben compartir tamaño")

    compared_pixels = 0
    absolute_sum = 0
    squared_sum = 0
    pixels_over_tolerance = 0
    max_channel_error = 0
    for reference_pixel, actual_pixel, mask_pixel in zip(
        reference.getdata(), actual.getdata(), active_mask.getdata(), strict=True
    ):
        if not mask_pixel:
            continue
        compared_pixels += 1
        errors = tuple(abs(int(left) - int(right)) for left, right in zip(reference_pixel, actual_pixel))
        absolute_sum += sum(errors)
        squared_sum += sum(error * error for error in errors)
        pixel_max = max(errors)
        max_channel_error = max(max_channel_error, pixel_max)
        if pixel_max > pixel_tolerance:
            pixels_over_tolerance += 1

    if compared_pixels == 0:
        raise VisualComparisonError("la combinación de regiones/máscaras no selecciona ningún píxel")
    channel_samples = compared_pixels * 3
    total_pixels = reference.width * reference.height
    return {
        "compared_pixels": compared_pixels,
        "ignored_pixels": total_pixels - compared_pixels,
        "channels": 3,
        "mae": round(absolute_sum / channel_samples, 6),
        "rmse": round(math.sqrt(squared_sum / channel_samples), 6),
        "max_channel_error": max_channel_error,
        "pixels_over_tolerance": pixels_over_tolerance,
        "fraction_over_tolerance": round(pixels_over_tolerance / compared_pixels, 9),
    }


def evaluate_metrics(metrics: Mapping[str, int | float], thresholds: Thresholds) -> list[str]:
    failures: list[str] = []
    if int(metrics["compared_pixels"]) < thresholds.min_compared_pixels:
        failures.append(
            f"compared_pixels={metrics['compared_pixels']} < {thresholds.min_compared_pixels}"
        )
    if float(metrics["mae"]) > thresholds.max_mae:
        failures.append(f"mae={metrics['mae']} > {thresholds.max_mae}")
    if float(metrics["rmse"]) > thresholds.max_rmse:
        failures.append(f"rmse={metrics['rmse']} > {thresholds.max_rmse}")
    if float(metrics["fraction_over_tolerance"]) > thresholds.max_changed_fraction:
        failures.append(
            "fraction_over_tolerance="
            f"{metrics['fraction_over_tolerance']} > {thresholds.max_changed_fraction}"
        )
    if (
        thresholds.max_changed_pixels is not None
        and int(metrics["pixels_over_tolerance"]) > thresholds.max_changed_pixels
    ):
        failures.append(
            f"pixels_over_tolerance={metrics['pixels_over_tolerance']} "
            f"> {thresholds.max_changed_pixels}"
        )
    return failures


def make_diff_image(
    reference: Image.Image,
    actual: Image.Image,
    active_mask: Image.Image,
) -> Image.Image:
    """Devuelve un mapa RGB de diferencia absoluta amplificado 4x."""
    output = Image.new("RGB", reference.size, (0, 0, 0))
    pixels: list[tuple[int, int, int]] = []
    for reference_pixel, actual_pixel, mask_pixel in zip(
        reference.getdata(), actual.getdata(), active_mask.getdata(), strict=True
    ):
        if not mask_pixel:
            pixels.append((0, 0, 0))
            continue
        pixels.append(
            tuple(
                min(255, abs(int(left) - int(right)) * 4)
                for left, right in zip(reference_pixel, actual_pixel)
            )
        )
    output.putdata(pixels)
    return output


def write_json(path: Path, payload: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def merge_threshold_mappings(
    base: Mapping[str, Any] | None,
    override: Mapping[str, Any] | None,
) -> dict[str, Any]:
    merged = dict(base or {})
    merged.update(override or {})
    return merged


def compare_paths(
    *,
    scene_id: str,
    reference_path: Path,
    actual_path: Path,
    target_size: tuple[int, int],
    thresholds: Thresholds,
    resize_mode: str = "stretch",
    resample_name: str = "lanczos",
    background: tuple[int, int, int] = (0, 0, 0),
    regions: Sequence[Region] = (),
    ignore_rects: Sequence[tuple[int, int, int, int]] = (),
    image_masks: Sequence[ImageMask] = (),
    diff_path: Path | None = None,
    report_path: Path | None = None,
) -> dict[str, Any]:
    reference_path = reference_path.resolve()
    actual_path = actual_path.resolve()
    if reference_path == actual_path:
        raise VisualComparisonError("reference y actual no pueden ser el mismo archivo")
    resolved_outputs = [
        output_path.resolve()
        for output_path in (diff_path, report_path)
        if output_path is not None
    ]
    if len(resolved_outputs) != len(set(resolved_outputs)):
        raise VisualComparisonError("diff y report no pueden usar el mismo archivo")
    for output_name, output_path in (("diff", diff_path), ("report", report_path)):
        if output_path is not None and output_path.resolve() in {reference_path, actual_path}:
            raise VisualComparisonError(f"{output_name} no puede sobrescribir un input")

    reference_source = load_image(reference_path)
    actual_source = load_image(actual_path)
    reference, actual = normalize_pair(
        reference_source,
        actual_source,
        target_size,
        resize_mode,
        resample_name,
        background,
    )
    active_mask = build_active_mask(target_size, regions, ignore_rects, image_masks)
    metrics = calculate_metrics(reference, actual, active_mask, thresholds.pixel_tolerance)
    overall_failures = evaluate_metrics(metrics, thresholds)
    scene_failures = list(overall_failures)

    region_results: list[dict[str, Any]] = []
    for region in regions:
        region_mask = build_active_mask(target_size, [region], ignore_rects, image_masks)
        region_thresholds = region.thresholds or thresholds
        region_metrics = calculate_metrics(
            reference,
            actual,
            region_mask,
            region_thresholds.pixel_tolerance,
        )
        region_failures = evaluate_metrics(region_metrics, region_thresholds)
        region_results.append(
            {
                "name": region.name,
                "rect": list(region.rect),
                "status": "fail" if region_failures else "pass",
                "thresholds": asdict(region_thresholds),
                "metrics": region_metrics,
                "failures": region_failures,
            }
        )
        scene_failures.extend(
            f"region {region.name}: {failure}" for failure in region_failures
        )

    report: dict[str, Any] = {
        "schema_version": SCHEMA_VERSION,
        "tool": "compare_visual_golden",
        "generated_at": utc_now(),
        "scene_id": scene_id,
        "status": "fail" if scene_failures else "pass",
        "failures": scene_failures,
        "reference": {
            "path": str(reference_path),
            "source_size": list(reference_source.size),
            "sha256": file_sha256(reference_path),
        },
        "actual": {
            "path": str(actual_path),
            "source_size": list(actual_source.size),
            "sha256": file_sha256(actual_path),
        },
        "normalization": {
            "viewport": list(target_size),
            "resize_mode": resize_mode,
            "resample": resample_name,
            "background": "#%02x%02x%02x" % background,
            "color_mode": "RGB",
        },
        "overall": {
            "status": "fail" if overall_failures else "pass",
            "thresholds": asdict(thresholds),
            "metrics": metrics,
            "failures": overall_failures,
        },
        "regions": region_results,
        "masks": [
            {"path": str(spec.path.resolve()), "invert": spec.invert}
            for spec in image_masks
        ],
        "ignore_rects": [list(rect) for rect in ignore_rects],
        "runtime": {"python": sys.version.split()[0], "pillow": PIL.__version__},
    }

    if diff_path is not None:
        diff_path = diff_path.resolve()
        diff_path.parent.mkdir(parents=True, exist_ok=True)
        make_diff_image(reference, actual, active_mask).save(diff_path, format="PNG")
        report["diff"] = {
            "path": str(diff_path),
            "mode": "absolute_rgb_x4",
        }
    if report_path is not None:
        write_json(report_path.resolve(), report)
    return report


def _manifest_base(manifest_path: Path, manifest: Mapping[str, Any]) -> Path:
    value = manifest.get("base_dir", ".")
    if not isinstance(value, str):
        raise VisualComparisonError("manifest.base_dir debe ser texto")
    return (manifest_path.parent / value).resolve()


def _resolve_path(base: Path, value: Any, context: str) -> Path:
    if not isinstance(value, str) or not value.strip():
        raise VisualComparisonError(f"{context}: ruta ausente o inválida")
    path = Path(value)
    return path if path.is_absolute() else base / path


def _parse_ignore_rects(values: Any, context: str) -> list[tuple[int, int, int, int]]:
    if values is None:
        return []
    if not isinstance(values, list):
        raise VisualComparisonError(f"{context}: debe ser una lista")
    return [parse_rect(value, f"{context}[{index}]") for index, value in enumerate(values)]


def _parse_image_masks(values: Any, base: Path, context: str) -> list[ImageMask]:
    if values is None:
        return []
    if not isinstance(values, list):
        raise VisualComparisonError(f"{context}: debe ser una lista")
    result: list[ImageMask] = []
    for index, value in enumerate(values):
        if isinstance(value, str):
            result.append(ImageMask(_resolve_path(base, value, f"{context}[{index}]")))
        elif isinstance(value, Mapping):
            result.append(
                ImageMask(
                    _resolve_path(base, value.get("path"), f"{context}[{index}].path"),
                    bool(value.get("invert", False)),
                )
            )
        else:
            raise VisualComparisonError(f"{context}[{index}]: máscara inválida")
    return result


def _parse_regions(
    values: Any,
    inherited_thresholds: Mapping[str, Any],
    context: str,
) -> list[Region]:
    if values is None:
        return []
    if not isinstance(values, list):
        raise VisualComparisonError(f"{context}: debe ser una lista")
    result: list[Region] = []
    names: set[str] = set()
    for index, value in enumerate(values):
        item_context = f"{context}[{index}]"
        if not isinstance(value, Mapping):
            raise VisualComparisonError(f"{item_context}: región inválida")
        name = value.get("name")
        if not isinstance(name, str) or not name.strip():
            raise VisualComparisonError(f"{item_context}.name: nombre obligatorio")
        if name in names:
            raise VisualComparisonError(f"{item_context}.name: nombre duplicado {name!r}")
        names.add(name)
        threshold_override = value.get("thresholds")
        if threshold_override is not None and not isinstance(threshold_override, Mapping):
            raise VisualComparisonError(f"{item_context}.thresholds: debe ser un objeto")
        thresholds = None
        if threshold_override is not None:
            thresholds = Thresholds.from_mapping(
                merge_threshold_mappings(inherited_thresholds, threshold_override),
                f"{item_context}.thresholds",
            )
        result.append(Region(name, parse_rect(value, item_context), thresholds))
    return result


def load_manifest(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise VisualComparisonError(f"no existe el manifiesto: {path}")
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise VisualComparisonError(f"manifiesto JSON inválido {path}: {exc}") from exc
    if not isinstance(value, dict):
        raise VisualComparisonError("el manifiesto debe ser un objeto JSON")
    if value.get("schema_version") != SCHEMA_VERSION:
        raise VisualComparisonError(
            f"schema_version debe ser {SCHEMA_VERSION}, se recibió {value.get('schema_version')!r}"
        )
    if not isinstance(value.get("defaults"), dict):
        raise VisualComparisonError("manifest.defaults debe ser un objeto")
    scenes = value.get("scenes")
    if not isinstance(scenes, list) or not scenes:
        raise VisualComparisonError("manifest.scenes debe ser una lista no vacía")
    identifiers: set[str] = set()
    for index, scene in enumerate(scenes):
        if not isinstance(scene, dict):
            raise VisualComparisonError(f"manifest.scenes[{index}] debe ser un objeto")
        identifier = scene.get("id")
        if not isinstance(identifier, str) or not identifier.strip():
            raise VisualComparisonError(f"manifest.scenes[{index}].id es obligatorio")
        if identifier in identifiers:
            raise VisualComparisonError(f"id de escena duplicado: {identifier}")
        identifiers.add(identifier)
    return value


def compare_manifest_scene(
    manifest_path: Path,
    manifest: Mapping[str, Any],
    scene: Mapping[str, Any],
    write_diff: bool,
) -> dict[str, Any]:
    base = _manifest_base(manifest_path, manifest)
    defaults = manifest["defaults"]
    assert isinstance(defaults, Mapping)
    scene_id = str(scene["id"])
    viewport_value = scene.get("viewport", defaults.get("viewport"))
    if viewport_value is None:
        raise VisualComparisonError(f"scene {scene_id}: viewport obligatorio")
    viewport = parse_size(viewport_value, f"scene {scene_id}.viewport")

    default_thresholds = defaults.get("thresholds")
    scene_thresholds = scene.get("thresholds")
    if default_thresholds is not None and not isinstance(default_thresholds, Mapping):
        raise VisualComparisonError("manifest.defaults.thresholds debe ser un objeto")
    if scene_thresholds is not None and not isinstance(scene_thresholds, Mapping):
        raise VisualComparisonError(f"scene {scene_id}.thresholds debe ser un objeto")
    threshold_mapping = merge_threshold_mappings(default_thresholds, scene_thresholds)
    thresholds = Thresholds.from_mapping(
        threshold_mapping,
        f"scene {scene_id}.thresholds",
    )

    resize_mode = str(scene.get("resize_mode", defaults.get("resize_mode", "stretch")))
    resample_name = str(scene.get("resample", defaults.get("resample", "lanczos")))
    background = parse_color(
        scene.get("background", defaults.get("background", "#000000")),
        f"scene {scene_id}.background",
    )
    regions = _parse_regions(scene.get("regions"), threshold_mapping, f"scene {scene_id}.regions")
    ignore_rects = _parse_ignore_rects(
        scene.get("ignore_rects"), f"scene {scene_id}.ignore_rects"
    )
    image_masks = _parse_image_masks(
        scene.get("masks"), base, f"scene {scene_id}.masks"
    )
    diff_value = scene.get("diff")
    diff_path = (
        _resolve_path(base, diff_value, f"scene {scene_id}.diff")
        if write_diff and diff_value is not None
        else None
    )
    return compare_paths(
        scene_id=scene_id,
        reference_path=_resolve_path(base, scene.get("reference"), f"scene {scene_id}.reference"),
        actual_path=_resolve_path(base, scene.get("actual"), f"scene {scene_id}.actual"),
        target_size=viewport,
        thresholds=thresholds,
        resize_mode=resize_mode,
        resample_name=resample_name,
        background=background,
        regions=regions,
        ignore_rects=ignore_rects,
        image_masks=image_masks,
        diff_path=diff_path,
    )


def run_manifest(
    manifest_path: Path,
    selected_ids: Sequence[str],
    *,
    select_all: bool,
    write_diffs: bool,
    report_path: Path | None,
    quiet: bool = False,
) -> tuple[int, dict[str, Any]]:
    manifest_path = manifest_path.resolve()
    manifest = load_manifest(manifest_path)
    scenes = manifest["scenes"]
    assert isinstance(scenes, list)
    by_id = {str(scene["id"]): scene for scene in scenes}
    if select_all and selected_ids:
        raise VisualComparisonError("usa --all o --scene, no ambos")
    if select_all:
        wanted = list(by_id)
    else:
        if not selected_ids:
            raise VisualComparisonError("selecciona al menos una escena con --scene o usa --all")
        missing = sorted(set(selected_ids) - set(by_id))
        if missing:
            raise VisualComparisonError(f"escenas no encontradas: {', '.join(missing)}")
        wanted = list(dict.fromkeys(selected_ids))

    results: list[dict[str, Any]] = []
    errors = 0
    failures = 0
    for scene_id in wanted:
        try:
            result = compare_manifest_scene(
                manifest_path, manifest, by_id[scene_id], write_diffs
            )
        except VisualComparisonError as exc:
            errors += 1
            result = {"scene_id": scene_id, "status": "error", "error": str(exc)}
        else:
            if result["status"] != "pass":
                failures += 1
        results.append(result)
        if not quiet:
            if result["status"] == "error":
                print(f"[ERROR] {scene_id}: {result['error']}")
            else:
                metrics = result["overall"]["metrics"]
                print(
                    f"[{result['status'].upper()}] {scene_id}: "
                    f"MAE={metrics['mae']} RMSE={metrics['rmse']} "
                    f"changed={metrics['pixels_over_tolerance']}/"
                    f"{metrics['compared_pixels']}"
                )

    status = "error" if errors else "fail" if failures else "pass"
    aggregate: dict[str, Any] = {
        "schema_version": SCHEMA_VERSION,
        "tool": "compare_visual_golden",
        "generated_at": utc_now(),
        "manifest": str(manifest_path),
        "status": status,
        "summary": {
            "selected": len(results),
            "passed": len(results) - failures - errors,
            "failed": failures,
            "errors": errors,
        },
        "scenes": results,
        "runtime": {"python": sys.version.split()[0], "pillow": PIL.__version__},
    }
    if report_path is None and manifest.get("report") is not None:
        report_path = _resolve_path(
            _manifest_base(manifest_path, manifest), manifest["report"], "manifest.report"
        )
    if report_path is not None:
        write_json(report_path.resolve(), aggregate)
    return (2 if errors else 1 if failures else 0), aggregate


def _parse_cli_region(value: str, index: int) -> Region:
    parts = value.split(":", 1)
    if len(parts) == 2:
        name, raw_rect = parts
    else:
        name, raw_rect = f"region_{index}", parts[0]
    rect = parse_rect(raw_rect.split(","), f"--region {value!r}")
    return Region(name, rect)


def _parse_cli_rect(value: str, option: str) -> tuple[int, int, int, int]:
    return parse_rect(value.split(","), f"{option} {value!r}")


def _threshold_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--pixel-tolerance", type=float, required=True)
    parser.add_argument("--max-mae", type=float, required=True)
    parser.add_argument("--max-rmse", type=float, required=True)
    parser.add_argument("--max-changed-fraction", type=float, required=True)
    parser.add_argument("--max-changed-pixels", type=int)
    parser.add_argument("--min-compared-pixels", type=int, default=1)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    direct = subparsers.add_parser("compare", help="compara un par de imágenes")
    direct.add_argument("reference", type=Path)
    direct.add_argument("actual", type=Path)
    direct.add_argument("--scene-id", default="direct")
    direct.add_argument("--viewport", help="WIDTHxHEIGHT; por defecto usa el golden")
    direct.add_argument("--resize-mode", choices=sorted(RESIZE_MODES), default="stretch")
    direct.add_argument("--resample", choices=sorted(RESAMPLING), default="lanczos")
    direct.add_argument("--background", default="#000000")
    direct.add_argument(
        "--region", action="append", default=[], metavar="[NAME:]X,Y,W,H"
    )
    direct.add_argument("--ignore-rect", action="append", default=[], metavar="X,Y,W,H")
    direct.add_argument("--mask", action="append", default=[], type=Path)
    direct.add_argument("--diff-out", type=Path)
    direct.add_argument("--report-out", type=Path)
    direct.add_argument("--quiet", action="store_true")
    _threshold_args(direct)

    manifest = subparsers.add_parser("manifest", help="ejecuta escenas de un manifiesto")
    manifest.add_argument("path", type=Path)
    selection = manifest.add_mutually_exclusive_group(required=True)
    selection.add_argument("--all", action="store_true")
    selection.add_argument("--scene", action="append", default=[])
    manifest.add_argument("--write-diffs", action="store_true")
    manifest.add_argument("--report-out", type=Path)
    manifest.add_argument("--quiet", action="store_true")
    return parser


def _direct_thresholds(args: argparse.Namespace) -> Thresholds:
    return Thresholds.from_mapping(
        {
            "pixel_tolerance": args.pixel_tolerance,
            "max_mae": args.max_mae,
            "max_rmse": args.max_rmse,
            "max_changed_fraction": args.max_changed_fraction,
            "max_changed_pixels": args.max_changed_pixels,
            "min_compared_pixels": args.min_compared_pixels,
        },
        "CLI thresholds",
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "manifest":
            code, _ = run_manifest(
                args.path,
                args.scene,
                select_all=args.all,
                write_diffs=args.write_diffs,
                report_path=args.report_out,
                quiet=args.quiet,
            )
            return code

        reference_source = load_image(args.reference.resolve())
        target_size = (
            parse_size(args.viewport, "--viewport")
            if args.viewport
            else reference_source.size
        )
        regions = [
            _parse_cli_region(value, index)
            for index, value in enumerate(args.region, start=1)
        ]
        result = compare_paths(
            scene_id=args.scene_id,
            reference_path=args.reference,
            actual_path=args.actual,
            target_size=target_size,
            thresholds=_direct_thresholds(args),
            resize_mode=args.resize_mode,
            resample_name=args.resample,
            background=parse_color(args.background, "--background"),
            regions=regions,
            ignore_rects=[
                _parse_cli_rect(value, "--ignore-rect") for value in args.ignore_rect
            ],
            image_masks=[ImageMask(path) for path in args.mask],
            diff_path=args.diff_out,
            report_path=args.report_out,
        )
        if not args.quiet:
            metrics = result["overall"]["metrics"]
            print(
                f"[{result['status'].upper()}] {result['scene_id']}: "
                f"MAE={metrics['mae']} RMSE={metrics['rmse']} "
                f"changed={metrics['pixels_over_tolerance']}/{metrics['compared_pixels']}"
            )
            for failure in result["failures"]:
                print(f"  - {failure}")
        return 0 if result["status"] == "pass" else 1
    except VisualComparisonError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
