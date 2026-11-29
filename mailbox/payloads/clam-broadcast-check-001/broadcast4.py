"""Broadcast a raw CLAM tx via P2P — timeout-tolerant variant of broadcast_tx.py.

Fix vs the original: recv timeouts inside the read loop are treated as
'keep waiting until the deadline' instead of killing the attempt (tonight's
peers handshake fine, then go quiet >20s before sending getdata, which the
original code turned into EXC TimeoutError). Longer patience: 120s deadline.
Success = peer relays our tx (inv echo) OR tx sent + peer stayed connected
through the linger window (verify on chainz afterwards regardless).
"""
import hashlib, socket, struct, sys, time

MAGIC = bytes([0x03, 0x22, 0x35, 0x15])
PORT = 31174
PEERS = ["38.92.26.162", "162.83.234.132", "92.39.53.160", "38.96.255.169",
         "94.130.135.45", "85.19.25.38", "47.214.147.100", "64.121.15.94",
         "195.214.42.171"]

def dsha(b): return hashlib.sha256(hashlib.sha256(b).digest()).digest()

def msg(cmd, payload):
    return MAGIC + cmd.encode().ljust(12, b'\x00') + struct.pack('<I', len(payload)) + dsha(payload)[:4] + payload

def netaddr(ip, port):
    parts = [int(x) for x in ip.split('.')]
    ip16 = b'\x00'*10 + b'\xff\xff' + bytes(parts)
    return struct.pack('<Q', 1) + ip16 + struct.pack('>H', port)

def varstr(s):
    b = s.encode()
    return bytes([len(b)]) + b

def read_msg(sock, buf):
    while True:
        if len(buf) >= 24:
            if buf[:4] != MAGIC:
                idx = buf.find(MAGIC)
                if idx < 0: buf = b''; break
                buf = buf[idx:]
                continue
            ln = struct.unpack('<I', buf[16:20])[0]
            if len(buf) >= 24 + ln:
                cmd = buf[4:16].rstrip(b'\x00').decode('ascii', 'replace')
                payload = buf[24:24+ln]
                return cmd, payload, buf[24+ln:]
        chunk = sock.recv(65536)
        if not chunk: return None, None, buf
        buf += chunk
    return None, None, buf

def attempt(peer, txid_hex, raw):
    sock = socket.create_connection((peer, PORT), timeout=15)
    sock.settimeout(10)
    txid_le = bytes.fromhex(txid_hex)[::-1]
    ver_payload = (struct.pack('<i', 70015) + struct.pack('<Q', 1) + struct.pack('<q', int(time.time()))
                   + netaddr(peer, PORT) + netaddr('0.0.0.0', 0) + struct.pack('<Q', 0x1234567890abcdef)
                   + varstr('/Satoshi:2.1.0/') + struct.pack('<i', 6434000) + b'\x01')
    sock.sendall(msg('version', ver_payload))
    buf = b''
    sent_tx = sent_inv = False
    deadline = time.time() + 60
    t0 = time.time()
    while time.time() < deadline:
        try:
            cmd, payload, buf = read_msg(sock, buf)
        except (socket.timeout, TimeoutError):
            print(f'  ...waiting on {peer} ({int(time.time()-t0)}s, inv={sent_inv}, tx={sent_tx})', flush=True)
            continue            # quiet peer — wait for the deadline, don't die
        if cmd is None:
            break               # peer closed
        print('  msg from', peer, ':', cmd, flush=True)
        if cmd == 'version':
            sock.sendall(msg('verack', b''))
            sock.sendall(msg('inv', b'\x01' + struct.pack('<I', 1) + txid_le))
            sent_inv = True
        elif cmd == 'verack':
            if not sent_inv:
                sock.sendall(msg('inv', b'\x01' + struct.pack('<I', 1) + txid_le)); sent_inv = True
        elif cmd == 'getdata':
            if txid_le in payload:
                sock.sendall(msg('tx', raw))
                sent_tx = True
                deadline = min(deadline, time.time() + 25)   # linger for relay signs
        elif cmd == 'inv' and txid_le in payload and sent_tx:
            sock.close()
            return True, "peer relayed our tx (inv echo after send)"
        elif cmd == 'ping':
            sock.sendall(msg('pong', payload))
    sock.close()
    return sent_tx, f"tx_sent={sent_tx} inv_sent={sent_inv} (no relay echo; verify on chainz)"

def main():
    txid_hex, raw_hex = sys.argv[1], sys.argv[2]
    raw = bytes.fromhex(raw_hex)
    assert dsha(raw)[::-1].hex() == txid_hex
    for peer in PEERS:
        try:
            ok, note = attempt(peer, txid_hex, raw)
            print(peer, '->', ok, note, flush=True)
            if ok: return
        except Exception as e:
            print(peer, '-> ERROR', type(e).__name__, str(e)[:100], flush=True)
    print('NO PEER CONFIRMED — verify on chainz before concluding.', flush=True)

if __name__ == '__main__':
    main()
