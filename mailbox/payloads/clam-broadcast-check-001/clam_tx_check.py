"""CLAM tx specimen check — NO network, NO send.

Reads tx.txt (line 1 = txid hex, line 2 = raw tx hex), validates the pair
exactly the way broadcast4.py will before it ever touches a peer:
  assert dsha(raw)[::-1].hex() == txid
Prints CLAM-TX-CHECK-OK with the raw byte count, or fails loudly.
Used by mailbox CHECK jobs to prove the payload set is coherent on the box.
"""
import hashlib
import sys


def dsha(b):
    return hashlib.sha256(hashlib.sha256(b).digest()).digest()


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "tx.txt"
    with open(path, "r", encoding="ascii") as f:
        lines = [ln.strip() for ln in f if ln.strip()]
    assert len(lines) >= 2, "tx.txt needs 2 lines: txid, raw hex"
    txid_hex, raw_hex = lines[0].lower(), lines[1].lower()
    assert len(txid_hex) == 64, f"txid must be 64 hex chars, got {len(txid_hex)}"
    raw = bytes.fromhex(raw_hex)  # raises on non-hex / odd length
    assert len(raw) >= 60, f"raw tx suspiciously short: {len(raw)} bytes"
    assert dsha(raw)[::-1].hex() == txid_hex, "txid does not match dsha(raw)"
    print(f"CLAM-TX-CHECK-OK txid={txid_hex} raw_bytes={len(raw)}")


if __name__ == "__main__":
    main()
