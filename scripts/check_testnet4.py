"""Smoke-test a compiled wallet FFI library without opening the installed wallet.

Run with a path to the dylib, shared object or DLL. On macOS call this with
each architecture's Python to test both halves of a universal binary.
"""

import ctypes
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import threading
import time


def check(library, data_dir, tor=None):
    os.environ["TEMPLAR_DATA_DIR"] = data_dir
    # Do not inherit the developer's node, lab or vault overrides.
    for key in list(os.environ):
        if key.startswith("TEMPLAR_") and key not in {
            "TEMPLAR_DATA_DIR", "TEMPLAR_TEST_FILTERS", "TEMPLAR_TEST_PAYJOIN"
        }:
            os.environ.pop(key)
    lib = ctypes.CDLL(str(Path(library).resolve()))
    lib.wallet_set_data_dir.argtypes = [ctypes.c_char_p]
    lib.wallet_set_data_dir.restype = ctypes.c_int
    lib.wallet_call.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    lib.wallet_call.restype = ctypes.c_void_p
    lib.wallet_free_string.argtypes = [ctypes.c_void_p]
    lib.wallet_free_string.restype = None
    if lib.wallet_set_data_dir(data_dir.encode()) != 0:
        raise RuntimeError("could not select a disposable directory")

    def call(method_name, **params):
        ptr = lib.wallet_call(method_name.encode(), json.dumps(params).encode())
        if not ptr:
            raise RuntimeError(method_name)
        try:
            response = json.loads(ctypes.string_at(ptr))
        finally:
            lib.wallet_free_string(ptr)
        if "ok" not in response:
            raise RuntimeError(method_name)
        return response["ok"]

    try:
        call("get_test_server")
    except RuntimeError:
        pass
    else:
        raise AssertionError("Ungated wallet")
    if tor:
        status = call("wallet_network", mode="tor", root=str(Path(data_dir) / "arti"),
                      token=secrets.token_hex(32))
        deadline = time.monotonic() + 135
        while status["progress"] < 100:
            assert time.monotonic() < deadline
            time.sleep(0.5)
            status = call("wallet_network", mode="status")
        assert status["mode"] == "tor" and status["peers"]
        print("Embedded Tor ready", flush=True)
    else:
        assert call("wallet_network", mode="direct")["mode"] == "direct"
    assert call("set_bitcoin_sync", method="filters") is True
    assert call("bitcoin_sync_progress")==[0,0,0]
    try:
        call("set_bitcoin_sync", method="invalid")
    except RuntimeError:
        pass
    else:
        raise AssertionError("Invalid sync provider accepted")
    assert call("set_bitcoin_sync", method="electrum") is True
    call("set_developer_nodes", developer="true", bitcoin="ssl://btc.invalid:50002",
         liquid="ssl://liq.invalid:50002", orderbook="https://book.invalid")
    endpoints=call("get_test_server")["active"]
    assert endpoints["bitcoin"]["electrum_url"]=="ssl://btc.invalid:50002"
    assert "liq.invalid:50002" in endpoints["liquid"]["backend_description"]
    assert endpoints["orderbook"]["origin"]["url"]=="https://book.invalid"
    call("set_developer_nodes", developer="false", bitcoin="", liquid="", orderbook="")

    bitcoin = call("get_test_server")["active"]["bitcoin"]
    assert bitcoin["network"] == "bitcoin-testnet4"
    assert bitcoin["electrum_url"].startswith("ssl://")
    password = secrets.token_urlsafe(24)
    call("setup_vault", passphrase=password)
    assert call("list_wallets") == []
    phrase = " ".join(call("generate_mnemonic", word_count=12))
    wallet = call("create_wallet", name="Smoke", mnemonic=phrase, liquid=tor is not None)
    assert call("list_wallets")[0]["network"] == "testnet4"
    receive = call("generate_receive_address", wallet_id=wallet["id"], asset="BTC")
    assert receive["address"].startswith("tb1")
    summary = call("get_wallet_summary", wallet_id=wallet["id"])
    assert summary["bitcoin_network"] == "bitcoin-testnet4"
    # Force a nonzero index. A silent database rebuild must fail this test.
    fresh = call("generate_receive_address", wallet_id=wallet["id"], asset="BTC", fresh=True)
    assert fresh["index"] > receive["index"]
    # Live checks are opt-in. The default packaging check stays offline.
    filters = os.getenv("TEMPLAR_TEST_FILTERS")
    payjoin = os.getenv("TEMPLAR_TEST_PAYJOIN")
    if payjoin:
        session = call("payjoin_receive_start", wallet_id=wallet["id"])
        assert "pj=" in session["uri"].lower()
        print("Payjoin receive link created", flush=True)
    if filters:
        if filters == "resume":
            assert call("sync_wallet", wallet_id=wallet["id"])["btc"] == "ok"
            print("Electrum checkpoint ready", flush=True)
        call("set_bitcoin_sync", method="filters")
        done = threading.Event()

        def progress():
            while not done.wait(10):
                print("Filter heights", call("bitcoin_sync_progress"), flush=True)

        worker = threading.Thread(target=progress, daemon=True)
        worker.start()
        try:
            for _ in range(2):
                result = call("sync_wallet", wallet_id=wallet["id"])
                heights = call("bitcoin_sync_progress")
                print("Filters", result["btc"] == "ok", heights, flush=True)
                assert result["btc"] == "ok"
                assert heights[0] == heights[1] == heights[2] >= 167700
        finally:
            done.set()
            worker.join()
            call("set_bitcoin_sync", method="electrum")
        if not tor:
            assert call("sync_wallet", wallet_id=wallet["id"])["btc"] == "ok"
            print("Direct Electrum passed", flush=True)
    if tor:
        result = call("sync_wallet", wallet_id=wallet["id"])
        for chain, status in result.items():
            print(chain, "synchronized" if status == "ok" else "failed", flush=True)
        assert result["btc"] == result["liquid"] == "ok"
        assert call("wallet_network", mode="status")["mode"] == "tor"
    assert call("list_wallets")[0]["id"] == wallet["id"]
    call("lock_vault")
    assert call("vault_status")["state"] == "locked"
    call("unlock_vault", passphrase=password)
    call("open_wallet", wallet_id=wallet["id"])
    reopened = call("generate_receive_address", wallet_id=wallet["id"], asset="BTC")
    assert (reopened["address"], reopened["index"]) == (fresh["address"], fresh["index"])
    call("lock_vault")
    root = Path(data_dir)
    assert any((root / "bitcoin-testnet4").glob("*.sqlite"))
    assert not any(root.glob("*.sqlite"))


def main():
    if len(sys.argv) != 2 or not __debug__:
        raise SystemExit("Usage: python3 scripts/check_testnet4.py PATH_TO_WALLET_FFI")
    # Keep the whole engine invocation isolated, including native stderr.
    # Do not echo diagnostics on failure as they may contain a descriptor.
    with tempfile.TemporaryDirectory(prefix="templar-ffi-") as directory:
        if sys.platform == "darwin":
            import platform
            command = ["/usr/bin/arch", "-" + platform.machine(), sys.executable]
        else:
            command = [sys.executable]
        run = subprocess.run(
            [
                *command, "-B", "-c",
                "from check_testnet4 import check; import sys; check(*sys.argv[1:])",
                str(Path(sys.argv[1]).resolve()), directory,
            ],
            cwd=Path(__file__).resolve().parent, capture_output=True,
            timeout=2700 if os.getenv("TEMPLAR_TEST_FILTERS") else 180 if os.getenv("TEMPLAR_TEST_PAYJOIN") else 60,
        )
        output = run.stdout + run.stderr
        if any(marker in output for marker in (b"slip77(", b"tpub", b"tprv", b"descriptor=ct(")):
            raise SystemExit("Wallet diagnostic output included private wallet data")
        if run.returncode:
            raise SystemExit("Testnet4 wallet FFI smoke test failed")
        print("Testnet4, Electrum and block filter selection, developer nodes and vault checks passed.")


if __name__ == "__main__":
    main()
