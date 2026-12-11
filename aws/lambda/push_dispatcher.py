"""Platform-agnostic call push dispatcher (Android FCM now, iOS APNs VoIP ready)."""

from __future__ import annotations

from typing import Any

import fcm_sender

_PUSHABLE_EVENT_TYPES = {"call.incoming", "call.ended", "call.declined"}


def build_push_data(envelope: dict[str, Any]) -> dict[str, str] | None:
    """Converts a signaling event envelope into a flat string map for native push."""
    ev_type = str(envelope.get("type") or "")
    if ev_type not in _PUSHABLE_EVENT_TYPES:
        return None

    if ev_type == "call.incoming":
        call = envelope.get("call")
        if not isinstance(call, dict):
            return None
        return {
            "type": "call.incoming",
            "callId": str(call.get("callId") or ""),
            "roomId": str(call.get("roomId") or ""),
            "kind": str(call.get("kind") or "audio"),
            "startedBy": str(call.get("startedBy") or ""),
            "startedByName": str(call.get("startedByName") or ""),
            "roomKind": str(call.get("roomKind") or "direct"),
            "roomName": str(call.get("roomName") or ""),
        }

    # call.ended / call.declined -> tell sleeping devices to stop ringing immediately
    return {
        "type": "call.ended",
        "callId": str(envelope.get("callId") or ""),
        "roomId": str(envelope.get("roomId") or ""),
        "reason": str(envelope.get("reason") or ev_type),
    }


def dispatch_call_event(
    envelope: dict[str, Any],
    registrations: list[dict[str, str]],
) -> tuple[int, list[str]]:
    """Dispatches a call signaling event to registered push tokens.

    Returns (sent_count, invalid_pks_to_delete).
    """
    data = build_push_data(envelope)
    if not data or not registrations:
        return 0, []

    ttl_seconds = 45 if data["type"] == "call.incoming" else 30
    sent = 0
    invalid_pks: list[str] = []

    for reg in registrations:
        pk = reg.get("pk") or ""
        token = reg.get("token") or ""
        token_type = reg.get("token_type") or ""
        if not token:
            continue

        if token_type == "fcm":
            status = fcm_sender.send_call_push(
                token=token,
                data=data,
                ttl_seconds=ttl_seconds,
            )
            if status == "sent":
                sent += 1
            elif status == "invalid_token" and pk:
                invalid_pks.append(pk)
        elif token_type == "apns_voip":
            # Phase 2 (iOS PushKit + CallKit): wire apns_voip_sender here using
            # reg["environment"] ("production"/"sandbox") and reg["app_id"] + ".voip".
            print(f"[push_dispatcher] APNs VoIP sender not yet configured; skipping {pk}")

    return sent, invalid_pks
