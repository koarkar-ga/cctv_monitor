#!/usr/bin/env python3
from __future__ import annotations

"""
Upload Android APK (or any release file) and update latest.json on DigitalOcean Spaces
using pure Python standard library (AWS Signature V4, zero third-party packages).

Required environment variables:
  DO_SPACES_KEY       DigitalOcean Spaces Access Key
  DO_SPACES_SECRET    DigitalOcean Spaces Secret Key
  DO_SPACES_BUCKET    Space (bucket) name
  DO_SPACES_REGION    Region slug (e.g. sgp1, nyc3, sfo3, fra1, ams3)
  DO_SPACES_PREFIX    Optional folder prefix (default: hik-tpp-monitor)
"""
import datetime
import hashlib
import hmac
import json
import os
import sys
import urllib.error
import urllib.request


def sign(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def get_signature_key(secret: str, date_stamp: str, region: str, service: str) -> bytes:
    k_date = sign(("AWS4" + secret).encode("utf-8"), date_stamp)
    k_region = sign(k_date, region)
    k_service = sign(k_region, service)
    return sign(k_service, "aws4_request")


def put_object(
    *,
    bucket: str,
    region: str,
    access_key: str,
    secret_key: str,
    object_key: str,
    data: bytes,
    content_type: str,
    acl: str = "public-read",
    cache_control: str | None = None,
) -> str:
    host = f"{bucket}.{region}.digitaloceanspaces.com"
    now = datetime.datetime.now(datetime.timezone.utc)
    amz_date = now.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = now.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(data).hexdigest()

    canonical_uri = "/" + object_key.lstrip("/")
    headers = {
        "host": host,
        "x-amz-acl": acl,
        "x-amz-content-sha256": payload_hash,
        "x-amz-date": amz_date,
    }
    if cache_control:
        headers["cache-control"] = cache_control

    signed_keys = sorted(headers.keys())
    canonical_headers = "".join(f"{k}:{headers[k]}\n" for k in signed_keys)
    signed_headers = ";".join(signed_keys)

    canonical_request = "\n".join(
        ["PUT", canonical_uri, "", canonical_headers, signed_headers, payload_hash]
    )
    credential_scope = f"{date_stamp}/{region}/s3/aws4_request"
    string_to_sign = "\n".join(
        [
            "AWS4-HMAC-SHA256",
            amz_date,
            credential_scope,
            hashlib.sha256(canonical_request.encode("utf-8")).hexdigest(),
        ]
    )
    signing_key = get_signature_key(secret_key, date_stamp, region, "s3")
    signature = hmac.new(
        signing_key, string_to_sign.encode("utf-8"), hashlib.sha256
    ).hexdigest()
    auth_header = (
        f"AWS4-HMAC-SHA256 Credential={access_key}/{credential_scope}, "
        f"SignedHeaders={signed_headers}, Signature={signature}"
    )

    url = f"https://{host}{canonical_uri}"
    req = urllib.request.Request(url, data=data, method="PUT")
    req.add_header("Authorization", auth_header)
    req.add_header("Content-Type", content_type)
    req.add_header("x-amz-acl", acl)
    req.add_header("x-amz-content-sha256", payload_hash)
    req.add_header("x-amz-date", amz_date)
    if cache_control:
        req.add_header("Cache-Control", cache_control)

    with urllib.request.urlopen(req, timeout=180) as resp:
        if resp.status not in (200, 201, 204):
            raise RuntimeError(f"Upload failed: HTTP {resp.status}")
    return url


def main() -> int:
    if len(sys.argv) < 4:
        print("Usage: upload_to_do.py <platform: android|windows|macos> <file_path> <version+build>")
        return 2

    platform = sys.argv[1].lower()
    file_path = sys.argv[2]
    ver_full = sys.argv[3]
    if "+" in ver_full:
        version, build_str = ver_full.split("+", 1)
        build_number = int(build_str)
    else:
        version, build_number = ver_full, 1

    access_key = os.environ.get("DO_SPACES_KEY", "").strip()
    secret_key = os.environ.get("DO_SPACES_SECRET", "").strip()
    bucket = os.environ.get("DO_SPACES_BUCKET", "").strip()
    region = os.environ.get("DO_SPACES_REGION", "sgp1").strip()
    prefix = os.environ.get("DO_SPACES_PREFIX", "hik-tpp-monitor").strip().strip("/")

    if not all([access_key, secret_key, bucket]):
        print("Missing DO_SPACES_KEY / DO_SPACES_SECRET / DO_SPACES_BUCKET env vars.", file=sys.stderr)
        return 1

    with open(file_path, "rb") as f:
        data = f.read()
    sha256 = hashlib.sha256(data).hexdigest()

    ext = os.path.splitext(file_path)[1].lower()
    content_type = {
        ".apk": "application/vnd.android.package-archive",
        ".zip": "application/zip",
        ".dmg": "application/x-apple-diskimage",
    }.get(ext, "application/octet-stream")

    remote_name = f"hik-tpp-monitor-{platform}-{version}{ext}"
    remote_key = f"{prefix}/{remote_name}" if prefix else remote_name
    print(f"Uploading {file_path} ({len(data):,} bytes) -> s3://{bucket}/{remote_key} ...")
    file_url = put_object(
        bucket=bucket,
        region=region,
        access_key=access_key,
        secret_key=secret_key,
        object_key=remote_key,
        data=data,
        content_type=content_type,
    )
    print(f"Uploaded: {file_url}")

    # Merge with existing latest.json if available
    manifest_key = f"{prefix}/latest.json" if prefix else "latest.json"
    manifest_url = f"https://{bucket}.{region}.digitaloceanspaces.com/{manifest_key}"
    manifest: dict = {}
    try:
        with urllib.request.urlopen(manifest_url, timeout=15) as resp:
            manifest = json.loads(resp.read().decode("utf-8"))
    except Exception:
        manifest = {}

    manifest["version"] = version
    manifest["buildNumber"] = build_number
    manifest["updatedAt"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    manifest["notes"] = f"Hik TPP Monitor v{version} (Build {build_number})"
    manifest[platform] = {"url": file_url, "sha256": sha256}

    manifest_bytes = json.dumps(manifest, indent=2).encode("utf-8")
    put_object(
        bucket=bucket,
        region=region,
        access_key=access_key,
        secret_key=secret_key,
        object_key=manifest_key,
        data=manifest_bytes,
        content_type="application/json",
        cache_control="no-cache",
    )
    print(f"Updated manifest: {manifest_url}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
