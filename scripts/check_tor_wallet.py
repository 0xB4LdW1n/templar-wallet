"""Live Tor integration with an empty disposable Testnet4 + Liquid wallet."""
import secrets
import subprocess
import sys
import tempfile
from check_testnet4 import check

if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 3:
        raise SystemExit("Pass paths to the unified dylib and helper")
    token = secrets.token_hex(32).encode()
    with tempfile.TemporaryDirectory() as root, subprocess.Popen(
        [sys.argv[2], "--session"], stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as helper:
        helper.stdin.write(token)
        helper.stdin.flush()
        port = None
        ready=False
        for line in helper.stdout:
            if line.startswith(b"PORT "):
                port = int(line.split()[1])
            if line.strip() == b"100":
                ready=True
            if line.startswith(b"PEERS ") and line.strip()!=b"PEERS":
                print("Connected relay count",len(line.strip().split(b",")),flush=True)
                break
        assert port and ready
        print("Tor ready", flush=True)
        check(sys.argv[1], root, (port, token, helper))
