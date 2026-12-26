"""APK metadata parser tests: real project APKs and synthetic binary XML."""

from __future__ import annotations

import struct
import zipfile
from pathlib import Path

import pytest

from app.services.apk_metadata import (
    ApkMetadata,
    ApkValidationError,
    read_apk_metadata,
)

SERVER_ROOT = Path(__file__).resolve().parent.parent
PROJECT_ROOT = SERVER_ROOT.parent
APK_DIR = PROJECT_ROOT / "mobile" / "build" / "app" / "outputs" / "flutter-apk"
MAX_SIZE = 400 * 1024 * 1024

TEST_PACKAGE = "com.paperfactory.erp.paper_factory_mobile.licensetest"
PRODUCTION_PACKAGE = "com.paperfactory.erp.paper_factory_mobile"


# --- Binary XML builder ----------------------------------------------------


def _len8(value: int) -> bytes:
    if value > 0x7F:
        return bytes([0x80 | (value >> 8), value & 0xFF])
    return bytes([value])


def _len16(value: int) -> bytes:
    if value > 0x7FFF:
        return struct.pack("<HH", 0x8000 | (value >> 16), value & 0xFFFF)
    return struct.pack("<H", value)


def _string_pool(strings: list[str], *, utf8: bool) -> bytes:
    data = bytearray()
    offsets = []
    for text in strings:
        offsets.append(len(data))
        if utf8:
            encoded = text.encode("utf-8")
            data += _len8(len(text)) + _len8(len(encoded)) + encoded + b"\x00"
        else:
            encoded = text.encode("utf-16-le")
            data += _len16(len(text)) + encoded + b"\x00\x00"
    header_size = 28
    strings_start = header_size + 4 * len(strings)
    body = struct.pack(
        "<IIIII", len(strings), 0, 0x100 if utf8 else 0, strings_start, 0
    )
    offsets_bytes = b"".join(struct.pack("<I", value) for value in offsets)
    chunk = body + offsets_bytes + bytes(data)
    return struct.pack("<HHI", 0x0001, header_size, 8 + len(chunk)) + chunk


def build_manifest(
    attributes: dict[str, object],
    *,
    utf8: bool = True,
    duplicate_manifest: bool = False,
    bad_attribute_name_index: bool = False,
) -> bytes:
    strings: list[str] = []

    def index(value: str) -> int:
        if value not in strings:
            strings.append(value)
        return strings.index(value)

    encoded_attributes = []
    for name, value in attributes.items():
        if isinstance(value, int):
            encoded_attributes.append((index(name), 0xFFFFFFFF, 0x10, value))
        else:
            encoded_attributes.append(
                (index(name), index(str(value)), 0x03, index(str(value)))
            )
    manifest_index = index("manifest")
    pool = _string_pool(strings, utf8=utf8)

    def element() -> bytes:
        attributes_bytes = b""
        for name_index, raw, value_type, data in encoded_attributes:
            if bad_attribute_name_index:
                name_index = 999
            attributes_bytes += struct.pack("<III", 0xFFFFFFFF, name_index, raw)
            attributes_bytes += struct.pack("<HBBI", 8, 0, value_type, data)
        extension = struct.pack(
            "<IIHHHHHH",
            0xFFFFFFFF,
            manifest_index,
            20,
            20,
            len(encoded_attributes),
            0,
            0,
            0,
        )
        size = 16 + len(extension) + len(attributes_bytes)
        return (
            struct.pack("<HHI", 0x0102, 16, size)
            + struct.pack("<II", 1, 0xFFFFFFFF)
            + extension
            + attributes_bytes
        )

    elements = element()
    if duplicate_manifest:
        elements += element()
    total = 8 + len(pool) + len(elements)
    return struct.pack("<HHI", 0x0003, 8, total) + pool + elements


def write_apk(
    tmp_path: Path,
    manifest: bytes,
    *,
    duplicate_manifest_entry: bool = False,
    stored: bool = False,
    include_manifest: bool = True,
    name: str = "fixture.apk",
) -> Path:
    path = tmp_path / name
    with zipfile.ZipFile(path, "w") as archive:
        if include_manifest:
            if stored:
                info = zipfile.ZipInfo("AndroidManifest.xml")
                info.compress_type = zipfile.ZIP_STORED
                archive.writestr(info, manifest)
            else:
                archive.writestr("AndroidManifest.xml", manifest)
            if duplicate_manifest_entry:
                archive.writestr("AndroidManifest.xml", manifest)
        archive.writestr("classes.dex", b"dex\n035\x00")
    return path


VALID_ATTRIBUTES = {
    "package": TEST_PACKAGE,
    "versionCode": 7,
    "versionName": "1.2.3",
}


# --- Real project APKs -----------------------------------------------------


@pytest.mark.skipif(
    not (APK_DIR / "app-debug.apk").exists(),
    reason="debug APK not built",
)
def test_real_licensetest_apk() -> None:
    metadata = read_apk_metadata(
        APK_DIR / "app-debug.apk", max_size_bytes=MAX_SIZE
    )
    assert isinstance(metadata, ApkMetadata)
    assert metadata.package_id == TEST_PACKAGE
    assert metadata.version_name == "1.0.1"
    assert metadata.version_code == 2
    assert metadata.size_bytes > 0
    assert len(metadata.sha256) == 64
    assert metadata.certificate_sha256 is None or (
        len(metadata.certificate_sha256) == 64
    )


@pytest.mark.skipif(
    not (APK_DIR / "app-release.apk").exists(),
    reason="release APK not built",
)
def test_real_release_apk_is_the_production_package() -> None:
    metadata = read_apk_metadata(
        APK_DIR / "app-release.apk", max_size_bytes=MAX_SIZE
    )
    # Explicitly NOT the .licensetest package.
    assert metadata.package_id == PRODUCTION_PACKAGE
    assert metadata.package_id != TEST_PACKAGE


# --- String pool encodings -------------------------------------------------


@pytest.mark.parametrize("utf8", [True, False])
def test_short_string_lengths(tmp_path: Path, utf8: bool) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES, utf8=utf8)
    metadata = read_apk_metadata(
        write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE
    )
    assert metadata.version_name == "1.2.3"
    assert metadata.version_code == 7


@pytest.mark.parametrize("utf8", [True, False])
def test_extended_string_lengths(tmp_path: Path, utf8: bool) -> None:
    # >127 bytes forces the two-byte UTF-8 length; >32767 chars forces the
    # extended UTF-16 length.
    long_name = "x" * 130 if utf8 else "ي" * 33000
    manifest = build_manifest(
        {**VALID_ATTRIBUTES, "versionName": long_name}, utf8=utf8
    )
    metadata = read_apk_metadata(
        write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE
    )
    assert metadata.version_name == long_name


# --- Malformed binary XML --------------------------------------------------


def test_invalid_string_index(tmp_path: Path) -> None:
    manifest = build_manifest(
        VALID_ATTRIBUTES, bad_attribute_name_index=True
    )
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE)


def test_invalid_chunk_size(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    broken = manifest[:-6]
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, broken), max_size_bytes=MAX_SIZE)


def test_duplicate_manifest_elements(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES, duplicate_manifest=True)
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE)


@pytest.mark.parametrize(
    "attributes",
    [
        {"package": TEST_PACKAGE},
        {"package": TEST_PACKAGE, "versionName": "1.0"},
        {"versionCode": 1, "versionName": "1.0"},
    ],
)
def test_missing_required_attributes(
    tmp_path: Path, attributes: dict[str, object]
) -> None:
    manifest = build_manifest(attributes)
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE)


def test_version_name_is_optional(tmp_path: Path) -> None:
    manifest = build_manifest({"package": TEST_PACKAGE, "versionCode": 3})
    metadata = read_apk_metadata(
        write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE
    )
    assert metadata.version_name == ""
    assert metadata.version_code == 3


def test_invalid_package_id_is_rejected(tmp_path: Path) -> None:
    manifest = build_manifest({**VALID_ATTRIBUTES, "package": "not a package"})
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE)


def test_unreasonable_compression_ratio(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    path = tmp_path / "ratio.apk"
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("AndroidManifest.xml", manifest)
        archive.writestr("blob.bin", b"\x00" * (2 * 1024 * 1024))
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=MAX_SIZE)


def test_invalid_integer_attribute_type(tmp_path: Path) -> None:
    manifest = build_manifest(
        {**VALID_ATTRIBUTES, "versionCode": "not-a-number"}
    )
    with pytest.raises(ApkValidationError):
        read_apk_metadata(write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE)


def test_version_code_major_matches_android_long_semantics(tmp_path: Path) -> None:
    manifest = build_manifest(
        {**VALID_ATTRIBUTES, "versionCode": 5, "versionCodeMajor": 2}
    )
    metadata = read_apk_metadata(
        write_apk(tmp_path, manifest), max_size_bytes=MAX_SIZE
    )
    # PackageInfo.getLongVersionCode() == (major << 32) | code
    assert metadata.version_code == (2 << 32) | 5


# --- ZIP level validation --------------------------------------------------


def test_duplicate_zip_entries(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    path = write_apk(tmp_path, manifest, duplicate_manifest_entry=True)
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=MAX_SIZE)


def test_zip_crc_failure(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    path = write_apk(tmp_path, manifest, stored=True)
    raw = bytearray(path.read_bytes())
    position = bytes(raw).find(manifest)
    assert position > 0
    raw[position + 10] ^= 0xFF
    path.write_bytes(bytes(raw))
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=MAX_SIZE)


def test_missing_manifest(tmp_path: Path) -> None:
    path = write_apk(
        tmp_path, b"", include_manifest=False
    )
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=MAX_SIZE)


def test_not_a_zip(tmp_path: Path) -> None:
    path = tmp_path / "not.apk"
    path.write_bytes(b"this is not an apk")
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=MAX_SIZE)


def test_size_limit(tmp_path: Path) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    path = write_apk(tmp_path, manifest)
    with pytest.raises(ApkValidationError):
        read_apk_metadata(path, max_size_bytes=10)


def test_malformed_manifests_raise_only_apk_validation_error(
    tmp_path: Path,
) -> None:
    manifest = build_manifest(VALID_ATTRIBUTES)
    for cut in (0, 4, 8, 12, 20, len(manifest) // 2, len(manifest) - 1):
        with pytest.raises(ApkValidationError):
            read_apk_metadata(
                write_apk(tmp_path, manifest[:cut], name=f"cut-{cut}.apk"),
                max_size_bytes=MAX_SIZE,
            )
