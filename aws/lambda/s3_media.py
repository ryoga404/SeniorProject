"""S3 presigned URL helpers for icons, chat attachments, post images, and class files."""

from __future__ import annotations

import os
from typing import Any

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

from errors import ApiError

_s3_client = None


def _region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "ap-southeast-2"


def _client():
    global _s3_client
    if _s3_client is None:
        region = _region()
        _s3_client = boto3.client(
            "s3",
            region_name=region,
            endpoint_url=f"https://s3.{region}.amazonaws.com",
            config=Config(
                signature_version="s3v4",
                s3={"addressing_style": "virtual"},
            ),
        )
    return _s3_client


def _bucket() -> str:
    return os.environ["MEDIA_BUCKET"]


def validate_s3_key(key: str, required_prefix: str) -> str:
    cleaned = key.strip()
    if not cleaned or ".." in cleaned or cleaned.startswith("/"):
        raise ApiError(400, "INVALID_S3_KEY", "Invalid media key")
    if not cleaned.startswith(required_prefix):
        raise ApiError(400, "INVALID_S3_KEY", "Media key prefix mismatch")
    return cleaned


def presign_put(key: str, content_type: str = "application/octet-stream", expires: int = 300) -> str:
    return _client().generate_presigned_url(
        "put_object",
        Params={
            "Bucket": _bucket(),
            "Key": key,
            "ContentType": content_type,
        },
        ExpiresIn=expires,
    )


def presign_get(key: str, expires: int = 300) -> str:
    return _client().generate_presigned_url(
        "get_object",
        Params={"Bucket": _bucket(), "Key": key},
        ExpiresIn=expires,
    )


def head_object(key: str) -> dict[str, Any] | None:
    try:
        return _client().head_object(Bucket=_bucket(), Key=key)
    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code", "")
        if code in ("404", "NoSuchKey", "NotFound"):
            return None
        raise


def delete_object(key: str | None) -> None:
    if not key:
        return
    try:
        _client().delete_object(Bucket=_bucket(), Key=key)
    except Exception:
        pass
