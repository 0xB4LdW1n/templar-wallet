"""Check the embedded Tor client with a disposable Testnet4 and Liquid wallet."""
import sys
import tempfile
from check_testnet4 import check

if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 2:
        raise SystemExit("Pass the path to the wallet FFI library")
    with tempfile.TemporaryDirectory() as root:
        check(sys.argv[1], root, tor=True)
