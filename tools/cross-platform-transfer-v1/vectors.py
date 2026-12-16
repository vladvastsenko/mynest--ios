#!/usr/bin/env python3
"""Synthetic test-vector reference only; never process a real archive."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import unicodedata

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

HEADER = b"VLADIXFR\x01\x01\x01\x00" + struct.pack(">I", 600_000)
BLOCK = 65536
PASSWORD = "fixture-Re\u0301sume\u0301-\u03a9"
SALTS = {"python": bytes(range(16)), "java": bytes(range(16, 32))}
CAP = 200_000  # Test corpus only; not a production cap.


def key(password, salt):
    value = unicodedata.normalize("NFC", password).encode("utf-8", "strict")
    if not 1 <= len(value) <= 1024 or b"\0" in value:
        raise ValueError("password bytes")
    return hashlib.pbkdf2_hmac("sha256", value, salt, 600_000, 32)


def frame(header, i, kind, body, cipher):
    prefix = struct.pack(">BI", kind, len(body))
    index = struct.pack(">Q", i)
    return prefix + cipher.encrypt(b"XFR1" + index, body, header + index + prefix)


def encode(direction, body):
    salt = SALTS[direction]
    header = HEADER + salt
    cipher = AESGCM(key(PASSWORD, salt))
    blocks = [body[i:i + BLOCK] for i in range(0, len(body), BLOCK)]
    final = struct.pack(">Q", len(body)) + hashlib.sha256(body).digest()
    return header + b"".join(frame(header, i, 0, b, cipher) for i, b in enumerate(blocks)) + frame(
        header, len(blocks), 1, final, cipher
    )


def decode(data, password):
    if len(data) < 32 or len(data) > CAP + 150 or data[:16] != HEADER:
        raise ValueError("header/cap")
    hdr = data[:32]
    aes = AESGCM(key(password, hdr[16:]))
    offset, i, blocks, total, short = 32, 0, [], 0, False
    while offset + 5 <= len(data):
        prefix = data[offset:offset + 5]
        kind, length = struct.unpack(">BI", prefix)
        if not (kind == 0 and not short and 1 <= length <= BLOCK or kind == 1 and length == 40):
            raise ValueError("frame")
        offset += 5
        end = offset + length + 16
        if end > len(data):
            raise ValueError("truncation")
        index = struct.pack(">Q", i)
        clear = aes.decrypt(b"XFR1" + index, data[offset:end], hdr + index + prefix)
        offset, i = end, i + 1
        if kind == 1:
            body = b"".join(blocks)
            if not blocks or offset != len(data) or clear != struct.pack(">Q", total) + hashlib.sha256(body).digest():
                raise ValueError("terminator/EOF")
            return body
        blocks.append(clear)
        short = length != BLOCK
        total += length
        if total > CAP:
            raise ValueError("body cap")
    raise ValueError("missing terminator")


def fixture(direction):
    records = json.dumps({"fixture": direction, "title": "Caf\u00e9 \u6771\u4eac"}, ensure_ascii=False,
                         separators=(",", ":"), sort_keys=True).encode()
    assets = {"records": records}
    if direction == "java":
        assets["asset_001"] = bytes((i * 13 + 19) & 255 for i in range(70_000))
    manifest = {"app": "mynest", "appSchema": 1, "createdUTC": "2026-01-01T00:00:00Z", "entries": [
        {"id": eid, "role": "records" if eid == "records" else "attachment",
         "size": len(assets[eid]), "sha256": hashlib.sha256(assets[eid]).hexdigest()}
        for eid in sorted(assets)
    ]}
    mb = json.dumps(manifest, separators=(",", ":"), sort_keys=True).encode()
    return struct.pack(">I", len(mb)) + mb + b"".join(assets[eid] for eid in sorted(assets))


def strict_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate key")
    return result


def verify_fixture(body):
    size = struct.unpack_from(">I", body)[0]
    assert 0 < size <= 1 << 20 and size + 4 <= len(body)
    obj = json.loads(body[4:4+size].decode("utf-8", "strict"), object_pairs_hook=strict_object)
    assert obj["app"] == "mynest" and obj["appSchema"] == 1
    offset = 4 + size
    assert [entry["id"] for entry in obj["entries"]] == sorted({entry["id"] for entry in obj["entries"]})
    for entry in obj["entries"]:
        asset = body[offset:offset+entry["size"]]
        assert len(asset) == entry["size"] and hashlib.sha256(asset).hexdigest() == entry["sha256"]
        offset += len(asset)
    assert offset == len(body)


def negative(wire):
    cursor, parts = 32, []
    while cursor < len(wire):
        size = struct.unpack_from(">I", wire, cursor + 1)[0]
        parts.append(wire[cursor:cursor + size + 21])
        cursor += size + 21
    flip = lambda pos: wire[:pos] + bytes([wire[pos] ^ 1]) + wire[pos+1:]
    yield "version", flip(8)
    yield "flags", flip(11)
    yield "frame-length", flip(33)
    yield "salt", flip(16)
    yield "data-tag", flip(32 + len(parts[0]) - 1)
    yield "truncated-final", wire[:-1]
    yield "no-final", wire[:-len(parts[-1])]
    yield "tail", wire + b"\x00"
    yield "missing-first", wire[:32] + b"".join(parts[1:])
    yield "duplicate-first", wire[:32] + parts[0] + b"".join(parts)
    yield "reordered", wire[:32] + b"".join([parts[1], parts[0], *parts[2:]])
    hdr = wire[:32]
    cipher = AESGCM(key(PASSWORD, hdr[16:]))
    authenticated_bad_final = frame(hdr, len(parts)-1, 1, bytes(40), cipher)
    yield "authenticated-bad-final", wire[:-len(parts[-1])] + authenticated_bad_final


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["vectors", "generate", "check"])
    parser.add_argument("folder", nargs="?", type=Path)
    args = parser.parse_args()
    if args.command == "vectors":
        vectors = {}
        for direction in SALTS:
            body = fixture(direction)
            wire = encode(direction, body)
            vectors[direction] = {
                "salt_hex": SALTS[direction].hex(), "body_bytes": len(body), "wire_bytes": len(wire),
                "body_sha256": hashlib.sha256(body).hexdigest(),
                "wire_sha256": hashlib.sha256(wire).hexdigest(),
            }
            if direction == "python":
                vectors[direction]["wire_hex"] = wire.hex()
        print(json.dumps(vectors, sort_keys=True, indent=2))
    elif args.command == "generate":
        for direction in SALTS:
            (args.folder / (direction + ".body")).write_bytes(fixture(direction))
        (args.folder / "python.vladi-transfer").write_bytes(encode("python", fixture("python")))
        for kind, body in negative(encode("java", fixture("java"))):
            (args.folder / ("bad-" + kind)).write_bytes(body)
    else:
        expected = json.loads(Path(__file__).with_name("vectors.json").read_text())
        for direction in SALTS:
            wire = (args.folder / (direction + ".vladi-transfer")).read_bytes()
            assert hashlib.sha256(wire).hexdigest() == expected[direction]["wire_sha256"]
            body = decode(wire, unicodedata.normalize("NFC", PASSWORD))
            assert body == fixture(direction)
            verify_fixture(body)
        for file in sorted(args.folder.glob("bad-*")):
            try:
                decode(file.read_bytes(), PASSWORD)
            except Exception:
                continue
            raise AssertionError("accepted " + file.name)
        try:
            decode(wire, PASSWORD + "wrong")
        except Exception:
            pass
        else:
            raise AssertionError("accepted wrong password")
        print("Python: both directions' golden hashes, strict fixture and invalid frames passed.")


if __name__ == "__main__":
    main()
