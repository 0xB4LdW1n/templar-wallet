# Templar core with embedded Tor

The wallet pins templarlib at Testnet4 revision 8a89865. This local Cargo
patch starts from the same core revision. It adds the authenticated TCP
tunnel, a Payjoin relay bridge, guards for cached Elements RPC calls and
a generation barrier for registry retries. Testnet4 network selection,
genesis validation and wallet storage match the pinned engine.

The GUI chooses a route in wallet-ffi before loading wallet data.
The FFI gate drains active calls before changing transports. Detached
registry retries take a generation lease. New networking paths must use
the routed HTTP, TCP or Electrum constructors or explicitly block Tor mode.

Run the offline unit tests with `cargo test --locked -p templar-core -p wallet-ffi`.
The optional `TEMPLAR_TEST_TOR_TIPS=1 cargo test -p wallet-ffi --lib bootstrap_embedded_client -- --ignored`
checks public testnet heights through the embedded client in temporary storage.
