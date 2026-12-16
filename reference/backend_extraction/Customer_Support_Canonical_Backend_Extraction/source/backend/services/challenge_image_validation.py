
"""Validate challenge card images before storage."""

from io import BytesIO
import logging
from pathlib import Path
import re
from typing import Any, Callable, Optional

from defusedxml import ElementTree as SafeET
from PIL import Image

from integrations.storage import public_media_api_url

logger = logging.getLogger(__name__)


MAX_IMAGE_BYTES = 2 * 1024 * 1024
MAX_RASTER_PIXELS = 16_000_000
SVG_NS = "http://www.w3.org/2000/svg"

SVG_ELEMENTS = {
    "svg", "g", "defs", "title", "desc",
    "path", "rect", "circle", "ellipse",
    "line", "polyline", "polygon",
    "linearGradient", "radialGradient", "stop",
    "clipPath", "text", "tspan",
}

SVG_ATTRIBUTES = {
    "id", "viewBox", "width", "height",
    "x", "y", "x1", "y1", "x2", "y2",
    "cx", "cy", "r", "rx", "ry", "d", "points",
    "fill", "stroke", "stroke-width",
    "stroke-linecap", "stroke-linejoin",
    "stroke-dasharray", "stroke-dashoffset",
    "fill-rule", "clip-rule", "opacity",
    "fill-opacity", "stroke-opacity",
    "transform", "preserveAspectRatio",
    "gradientUnits", "gradientTransform",
    "spreadMethod", "fx", "fy", "offset",
    "stop-color", "stop-opacity",
    "clip-path", "clipPathUnits",
    "font-size", "font-family",
    "font-weight", "text-anchor",
    "dominant-baseline",
}

INTERNAL_REF = re.compile(
    r"url\(\s*#[A-Za-z_][\w.:-]*\s*\)\Z",
    re.IGNORECASE,
)

UNSAFE_VALUE = re.compile(
    r"[<>;\\]|(?:https?|javascript|data|file)\s*:",
    re.IGNORECASE,
)


def validate_challenge_image(
    contents: bytes,
    filename: str,
    content_type: str,
) -> tuple[bytes, str, str]:
    """Return validated bytes, MIME type and extension."""

    if not contents or len(contents) > MAX_IMAGE_BYTES:
        raise ValueError("Image must be between 1 byte and 2 MB")

    extension = Path(filename or "").suffix.lower()

    mime_types = {
        ".png": "image/png",
        ".webp": "image/webp",
        ".svg": "image/svg+xml",
    }

    mime = mime_types.get(extension)

    if mime is None:
        raise ValueError("Only PNG, WebP and SVG are supported")

    supplied_type = (
        (content_type or "")
        .split(";", 1)[0]
        .strip()
        .lower()
    )

    if supplied_type != mime:
        raise ValueError("Image MIME type does not match extension")

    if extension == ".svg":
        try:
            root = SafeET.fromstring(
                contents,
                forbid_dtd=True,
                forbid_entities=True,
                forbid_external=True,
            )
        except Exception as exc:
            raise ValueError("Invalid or unsafe SVG XML") from exc

        if root.tag != f"{{{SVG_NS}}}svg":
            raise ValueError("Invalid SVG root element")

        for element in root.iter():
            if not isinstance(element.tag, str):
                raise ValueError("Unsupported SVG element")

            prefix = f"{{{SVG_NS}}}"

            if not element.tag.startswith(prefix):
                raise ValueError("Unsupported SVG namespace")

            element_name = element.tag[len(prefix):]

            if element_name not in SVG_ELEMENTS:
                raise ValueError("Unsupported SVG element")

            for name, value in element.attrib.items():
                if name not in SVG_ATTRIBUTES:
                    raise ValueError("Unsafe SVG attribute")

                if UNSAFE_VALUE.search(value):
                    raise ValueError("Unsafe SVG attribute value")

                if re.search(r"url\s*\(", value, re.I):
                    if not (
                        name in {"fill", "stroke", "clip-path"}
                        and INTERNAL_REF.fullmatch(value)
                    ):
                        raise ValueError("Unsafe SVG reference")

    else:
        expected_format = (
            "PNG" if extension == ".png" else "WEBP"
        )

        try:
            with Image.open(BytesIO(contents)) as image:
                if image.format != expected_format:
                    raise ValueError("Image format mismatch")

                if (
                    image.width <= 0
                    or image.height <= 0
                    or image.width * image.height > MAX_RASTER_PIXELS
                ):
                    raise ValueError("Image dimensions exceed limits")

                image.verify()

            with Image.open(BytesIO(contents)) as image:
                image.load()

        except ValueError:
            raise
        except Exception as exc:
            raise ValueError("Invalid or corrupt image") from exc

    return contents, mime, extension.lstrip(".")


def resolve_card_image_info(
    image_key: Optional[str],
    challenge_id: str = "",
    url_builder: Callable[[str, str], str] = public_media_api_url,
) -> tuple[Optional[str], bool]:
    """Resolve a stored admin-uploads image key to a public media URL and SVG flag."""
    if not image_key:
        return None, False

    prefix = "admin-uploads/"
    if not image_key.startswith(prefix):
        logger.error("Invalid image key for challenge %s", challenge_id)
        return None, False

    object_path = image_key[len(prefix):]
    if not object_path:
        return None, False

    image_url = url_builder("admin-uploads", object_path)
    return image_url, object_path.lower().endswith(".svg")


def card_image_payload(
    image_key: Optional[str],
    challenge_id: str = "",
    url_builder: Callable[[str, str], str] = public_media_api_url,
) -> dict[str, Any]:
    """Build standard challenge card image response fields from a stored key."""
    image_url, is_svg = resolve_card_image_info(
        image_key, challenge_id, url_builder=url_builder
    )
    return {
        "card_image_url": image_url,
        "image_url": image_url,
        "is_svg": is_svg,
    }

