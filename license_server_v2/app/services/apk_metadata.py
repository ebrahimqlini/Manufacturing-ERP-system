"""APK metadata extraction for update releases."""

from __future__ import annotations

import hashlib
import re
import struct
import zipfile
from dataclasses import dataclass
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs7

MANIFEST_ENTRY = "AndroidManifest.xml"
_STRING_POOL, _XML, _START_ELEMENT = 0x0001, 0x0003, 0x0102
_TYPE_STRING, _TYPE_INT_DEC, _TYPE_INT_HEX = 0x03, 0x10, 0x11
_NO_ENTRY = 0xFFFFFFFF
_PACKAGE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$")
_MAX_ENTRIES, _MAX_TOTAL, _MAX_ENTRY = 100_000, 4 << 30, 1 << 30
_MAX_RATIO, _RATIO_MIN, _MAX_MANIFEST = 200, 1 << 20, 10 << 20

class ApkValidationError(ValueError):
    """The file is not a usable APK for release management."""


@dataclass(frozen=True)
class ApkMetadata:
    package_id: str
    version_code: int
    version_name: str
    sha256: str
    size_bytes: int
    certificate_sha256: str | None

def read_apk_metadata(path: Path, *, max_size_bytes: int) -> ApkMetadata:
    try:
        size = path.stat().st_size
    except OSError as exc:
        raise ApkValidationError("The uploaded file cannot be read.") from exc
    if size <= 0:
        raise ApkValidationError("The uploaded file is empty.")
    if size > max_size_bytes:
        raise ApkValidationError("The uploaded file exceeds the size limit.")

    digest = hashlib.sha256()
    try:
        with path.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1 << 20), b""):
                digest.update(chunk)
    except OSError as exc:
        raise ApkValidationError("The uploaded file cannot be read.") from exc

    try:
        with zipfile.ZipFile(path) as archive:
            names = archive.namelist()
            if len(names) > _MAX_ENTRIES:
                raise ApkValidationError("The APK contains too many entries.")
            if len(names) != len(set(names)):
                raise ApkValidationError("The APK contains duplicate zip entries.")
            if MANIFEST_ENTRY not in names:
                raise ApkValidationError("AndroidManifest.xml is missing.")
            infos = archive.infolist()
            if sum(info.file_size for info in infos) > _MAX_TOTAL:
                raise ApkValidationError("The APK uncompressed size is unreasonable.")
            for info in infos:
                if info.file_size > _MAX_ENTRY:
                    raise ApkValidationError("An APK entry exceeds the size limit.")
                if (
                    info.file_size > _RATIO_MIN
                    and info.compress_size > 0
                    and info.file_size / info.compress_size > _MAX_RATIO
                ):
                    raise ApkValidationError(
                        "An APK entry has an unreasonable compression ratio."
                    )
            if archive.getinfo(MANIFEST_ENTRY).file_size > _MAX_MANIFEST:
                raise ApkValidationError("AndroidManifest.xml is unreasonably large.")
            if archive.testzip() is not None:
                raise ApkValidationError("The APK zip archive is corrupted.")
            manifest = archive.read(MANIFEST_ENTRY)
            certificate = _certificate(archive, set(names))
    except ApkValidationError:
        raise
    except (
        zipfile.BadZipFile,
        zipfile.LargeZipFile,
        OSError,
        EOFError,
        RuntimeError,
    ) as exc:
        raise ApkValidationError("The file is not a valid APK archive.") from exc


    try:
        package_id, version_code, version_name = _parse_manifest(manifest)
    except ApkValidationError:
        raise
    except (struct.error, IndexError, UnicodeDecodeError, ValueError) as exc:
        raise ApkValidationError("AndroidManifest.xml could not be parsed.") from exc
    return ApkMetadata(
        package_id=package_id,
        version_code=version_code,
        version_name=version_name,
        sha256=digest.hexdigest(),
        size_bytes=size,
        certificate_sha256=certificate,
    )


def _certificate(archive, names):
    candidates = sorted(
        name
        for name in names
        if name.startswith("META-INF/")
        and name.upper().endswith((".RSA", ".DSA", ".EC"))
    )
    if not candidates:
        return None
    try:
        certificates = pkcs7.load_der_pkcs7_certificates(archive.read(candidates[0]))
        if not certificates:
            return None
        der = certificates[0].public_bytes(serialization.Encoding.DER)
        return hashlib.sha256(der).hexdigest()
    except Exception:
        return None


def _parse_manifest(data):
    if len(data) < 8:
        raise ApkValidationError("AndroidManifest.xml is truncated.")
    chunk_type, header_size, total_size = struct.unpack_from("<HHI", data, 0)
    if chunk_type != _XML or header_size < 8:
        raise ApkValidationError("AndroidManifest.xml is not binary XML.")
    if total_size != len(data):
        raise ApkValidationError("AndroidManifest.xml has an inconsistent size.")
    if header_size > total_size:
        raise ApkValidationError("AndroidManifest.xml header exceeds the chunk.")
    strings, found, parsed, offset = [], 0, None, header_size
    while offset + 8 <= total_size:
        kind, size_header, size = struct.unpack_from("<HHI", data, offset)
        if (
            size < 8
            or size_header < 8
            or size_header > size
            or offset + size > total_size
        ):
            raise ApkValidationError("AndroidManifest.xml has a malformed chunk.")
        if kind == _STRING_POOL:
            strings = _parse_strings(data, offset, size_header, size)
        elif kind == _START_ELEMENT:
            result = _parse_element(data, offset, size_header, size, strings)
            if result is not None:
                found, parsed = found + 1, result
        offset += size
    if offset != total_size:
        raise ApkValidationError("AndroidManifest.xml ends inside a chunk.")
    if found == 0 or parsed is None:
        raise ApkValidationError("No manifest element was found.")
    if found > 1:
        raise ApkValidationError("Duplicate manifest elements are ambiguous.")
    return parsed


def _parse_strings(data, offset, header_size, size):
    if header_size < 28 or offset + header_size > offset + size:
        raise ApkValidationError("String pool header is truncated.")
    count, styles, flags, strings_start = struct.unpack_from("<IIII", data, offset + 8)
    styles_start = struct.unpack_from("<I", data, offset + 24)[0]
    if offset + header_size + count * 4 > offset + size:
        raise ApkValidationError("String pool offsets exceed the chunk.")
    utf8, base, limit = bool(flags & 0x100), offset + strings_start, offset + size
    if base < offset + header_size + count * 4 or base > limit:
        raise ApkValidationError("String pool data is outside the chunk.")
    if styles:
        if offset + header_size + (count + styles) * 4 > offset + size:
            raise ApkValidationError("String pool style offsets exceed the chunk.")
        if not (offset + header_size + count * 4 <= offset + styles_start <= limit):
            raise ApkValidationError("String pool style data is outside the chunk.")
        for index in range(styles):
            position = struct.unpack_from(
                "<I", data, offset + header_size + (count + index) * 4
            )[0]
            if styles_start + position >= limit:
                raise ApkValidationError("String pool style entry is out of range.")
    result = []
    for index in range(count):
        cursor = base + struct.unpack_from("<I", data, offset + header_size + index * 4)[0]
        if cursor >= limit:
            raise ApkValidationError("String pool entry is out of range.")
        if utf8:
            _, cursor = _length8(data, cursor, limit)
            length, cursor = _length8(data, cursor, limit)
            if cursor + length + 1 > limit or data[cursor + length] != 0:
                raise ApkValidationError("String pool entry is truncated.")
            result.append(data[cursor : cursor + length].decode("utf-8"))
        else:
            length, cursor = _length16(data, cursor, limit)
            if (
                cursor + length * 2 + 2 > limit
                or data[cursor + length * 2] != 0
                or data[cursor + length * 2 + 1] != 0
            ):
                raise ApkValidationError("String pool entry is truncated.")
            result.append(data[cursor : cursor + length * 2].decode("utf-16-le"))
    return result


def _length8(data, cursor, limit):
    if cursor >= limit:
        raise ApkValidationError("String length is truncated.")
    value, cursor = data[cursor], cursor + 1
    if value & 0x80:
        if cursor >= limit:
            raise ApkValidationError("String length is truncated.")
        value, cursor = ((value & 0x7F) << 8) | data[cursor], cursor + 1
    return value, cursor


def _length16(data, cursor, limit):
    if cursor + 2 > limit:
        raise ApkValidationError("String length is truncated.")
    value, cursor = struct.unpack_from("<H", data, cursor)[0], cursor + 2
    if value & 0x8000:
        if cursor + 2 > limit:
            raise ApkValidationError("String length is truncated.")
        value = ((value & 0x7FFF) << 16) | struct.unpack_from("<H", data, cursor)[0]
        cursor += 2
    return value, cursor


def _parse_element(data, offset, header_size, size, strings):
    if header_size < 16 or offset + header_size + 20 > offset + size:
        raise ApkValidationError("Start element header is truncated.")
    _ns, name_index, attr_start, attr_size, attr_count = struct.unpack_from(
        "<IIHHH", data, offset + 16
    )
    if _str(strings, name_index) != "manifest":
        return None
    if attr_size < 20 or attr_count == 0:
        raise ApkValidationError("Manifest attributes are malformed.")
    base = offset + header_size + attr_start
    if base + attr_count * attr_size > offset + size:
        raise ApkValidationError("Manifest attributes exceed the chunk.")
    package, code, major, name = None, None, 0, None
    seen = set()
    for index in range(attr_count):
        attr = base + index * attr_size
        _namespace, attr_name, raw = struct.unpack_from("<III", data, attr)
        _attr_size, _res0, value_type, value = struct.unpack_from("<HBBI", data, attr + 12)
        attribute = _str(strings, attr_name)
        chosen = raw if raw != _NO_ENTRY else value
        if attribute in {"package", "versionCode", "versionCodeMajor", "versionName"}:
            if attribute in seen:
                raise ApkValidationError("Manifest contains duplicate attributes.")
            seen.add(attribute)
        if attribute == "package":
            package = _str(strings, chosen)
            if value_type != _TYPE_STRING:
                raise ApkValidationError("Manifest package is not a string.")
        elif attribute == "versionCode":
            code = _int(strings, value_type, value, raw)
        elif attribute == "versionCodeMajor":
            major = _int(strings, value_type, value, raw)
        elif attribute == "versionName":
            name = _str(strings, chosen)
            if value_type != _TYPE_STRING:
                raise ApkValidationError("Manifest versionName is not a string.")
    if not package or code is None:
        raise ApkValidationError("Manifest lacks package or versionCode.")
    if not _PACKAGE.fullmatch(package):
        raise ApkValidationError("Manifest package id is invalid.")
    if not (0 <= code <= 0xFFFFFFFF) or not (0 <= major <= 0xFFFFFFFF):
        raise ApkValidationError("Manifest version code is out of range.")
    return package, (major << 32) | code, name or ""


def _int(strings, value_type, value, raw):
    if value_type in (_TYPE_INT_DEC, _TYPE_INT_HEX):
        return value
    if value_type == _TYPE_STRING:
        try:
            return int(_str(strings, raw if raw != _NO_ENTRY else value))
        except ValueError as exc:
            raise ApkValidationError("Manifest integer is invalid.") from exc
    raise ApkValidationError("Manifest integer has an unsupported type.")


def _str(strings, index):
    if index < 0 or index >= len(strings):
        raise ApkValidationError("Invalid string index.")
    return strings[index]
