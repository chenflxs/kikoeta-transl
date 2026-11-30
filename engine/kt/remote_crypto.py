"""远程设置接口的字段级加密。

Kikoeta 客户端在 `PUT /api/v1/settings` 中把 `api_key` 用 Basic Auth 口令派生的
AES-256-GCM 密钥加密后再发送，避免抓包或日志里直接出现明文。约定格式：

    v1.<base64url(nonce[12] || ciphertext || tag[16])>

密钥参数与客户端 `kt_settings_cipher.dart` 保持一致：PBKDF2-HMAC-SHA256、
固定盐 `kikoeta-transl-settings-v1`、120000 轮、32 字节。
"""

from __future__ import annotations

import base64
import hashlib

FIELD_PREFIX = "v1."
SALT = b"kikoeta-transl-settings-v1"
ITERATIONS = 120_000
NONCE_BYTES = 12
KEY_BYTES = 32


def _b64decode(value: str) -> bytes:
    padding = "=" * (-len(value) % 4)
    return base64.urlsafe_b64decode(value + padding)


def derive_key(password: str) -> bytes:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), SALT, ITERATIONS, KEY_BYTES
    )


def is_encrypted(value: object) -> bool:
    return isinstance(value, str) and value.startswith(FIELD_PREFIX)


def decrypt_field(value: str, password: str) -> str:
    """解密 `v1.` 前缀的字段；没有前缀时按旧版明文原样返回。"""
    if not value.startswith(FIELD_PREFIX):
        return value
    try:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    except ImportError as exc:  # pragma: no cover - 依赖缺失时的兜底
        raise ValueError("服务端缺少 cryptography 依赖，无法解密远程设置") from exc
    blob = _b64decode(value[len(FIELD_PREFIX):])
    if len(blob) <= NONCE_BYTES:
        raise ValueError("加密字段格式无效")
    try:
        return AESGCM(derive_key(password)).decrypt(
            blob[:NONCE_BYTES], blob[NONCE_BYTES:], None
        ).decode("utf-8")
    except Exception as exc:  # noqa: BLE001 - 统一转换成 400 提示
        raise ValueError(
            "无法解密设置字段，请确认 Kikoeta 与 KT 的用户名和密码一致"
        ) from exc
