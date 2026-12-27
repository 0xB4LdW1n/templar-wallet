# Templar Wallet Testnet4 on desktop and Android

The same bundle supports direct connections and Tor. The wallet chooser
and the sidebar show a grey onion for direct mode, and a purple onion
when the Tor route is active. The tooltip names the current mode.
Settings → Network → Tor also controls the next launch. The startup
preference is independent of the current session and defaults to off.
The first request in direct mode can occur before the user opens a wallet.
Enable startup Tor before closing the app to avoid this on future launches.

## Switching

The host retires Flutter HTTP clients, suspends new native calls and
drains active calls, including the fetch phase of Bitcoin sync. The
session only turns purple after bootstrap and installation of both
transports. A Tor failure never selects direct mode. Retry Tor or
confirm a direct connection. Previously transmitted data cannot be
rerouted. Electrum servers can still see wallet queries.

Wallet traffic uses authenticated SOCKS5 (Electrum with verified TLS)
and CONNECT (HTTPS). Only numeric loopback addresses reach the local
bridge. Arti reports the TCP peers it currently holds open, including
directory connections. This cannot identify the middle or exit hop of
a circuit. The list is ephemeral. Arti stores its state and cache in the application support directory.

Tor blocks external links, plaintext HTTP, Elements RPC, the independent
HWI executable and the Jade PIN server. Payjoin directory keys use HTTPS
to the relay through Arti and a second TLS connection to the directory
inside the relay tunnel. Use direct mode for local regtest.

## Bitcoin sync

Settings → Network → Bitcoin sync selects Electrum (default) or Block
filters for Testnet4. The preference is restored before startup sync.
Switching starts a sync of the current Bitcoin wallet. A failure never
changes the selected method. Regtest and Liquid keep their own backends.

BDK Kyoto checks filters locally, starting at genesis for a new database
and resuming from the wallet checkpoint with a reorg overlap. It downloads
matching blocks. The first run can take several minutes. Only confirmed
incoming transactions can be discovered this way. Broadcast, some CPFP
fee lookups and explicit cross-chain transaction queries still use Electrum.
A single peer may omit data. This is a test build, not a full node.

Kyoto uses a per-scan loopback SOCKS adapter in Tor mode. It permits
Testnet4 IPv4 peers on port 48333 and sends DNS seed resolution through
the authenticated bridge. The initial set rotates among five public peers
learned from Testnet4 gossip and checked over Tor. Normal peer discovery
remains enabled. This build rejects a tip below 167700 or a rollback
of more than seven blocks relative to the stored checkpoint. These checks
cannot detect every stale tip.
Three minutes without progress ends a scan. Try syncing again if a peer
or exit goes offline.

View and verify asks for three distinct random positions after the words
are hidden. The reminder date is separate from the full key comparison
used for wallets without a local recovery phrase.

## Developer mode

Settings → Advanced reveals LiquiDEX, Peg and Loans switches and the
regtest, lab and server editors. Templar Protocol follows Loans. Payjoin
receive is independent. A node change closes the wallet to invalidate
cached backends. Empty fields restore defaults. Public Electrum overrides
require ssl://host:port and the order book requires HTTPS except on
loopback. Explicit environment pins take precedence. Disabling developer
mode requires leaving regtest and disconnecting any test server first.

## Local build

Run `./scripts/build_debug_desktop_android.sh` from the repository root on macOS.
Both builds include Arti and compact filters. No helper process or build flags
are required. The macOS debug app uses the usual vault. Older preview builds
with a different bundle identifier may use separate preferences and storage.

Run `python3 -B scripts/check_testnet4.py PATH_TO_WALLET_FFI` for the
offline bridge check or `python3 -B scripts/check_tor_wallet.py PATH_TO_WALLET_FFI`
for a live check with a disposable wallet. Set `TEMPLAR_TEST_FILTERS=resume`
for the latter to test compact filters after an Electrum checkpoint.
