# Changelog

All notable changes to Templar Wallet. Versions follow
[Semantic Versioning](https://semver.org); while the version starts with 0,
any release may change anything.

## [0.1.2]

### Sync and settings

- Settings → Network → Bitcoin sync switches between Electrum and compact
  block filters. Both work with the embedded Tor client. The wallet shows
  scan progress and saves the choice independently of developer mode.
- Settings → Advanced → Developer mode reveals regtest, server overrides,
  LiquiDEX, Peg and Loans. An empty override inherits the startup node.
- The recovery phrase screen hides the words before checking three positions.
  The Security section keeps wallet metadata export and import.

### Bitcoin Testnet4

- Desktop and Android use the same Testnet4 engine and embedded Tor client.
  Liquid stays on Liquid testnet. Existing Bitcoin Testnet3 databases and
  Payjoin sessions stay separate. Sync to discover Testnet4 activity.
- Old BTC–Liquid swaps are read-only. The existing swap coordinator and
  SideSwap peg cannot verify Testnet4 support. Liquid-only swaps remain available.

### Wallet setup and everyday use

- Dashboard shares the selected chain across the balance, chart, ring and
  recent activity. Pending incoming amounts appear beside the balance.
  Pull down on Android to sync.
- Send now guides you through network, recipients, fees and coins, then
  review. The address picker can generate another unused address.
- Settings → Security → Wallet metadata exports a plaintext JSON file.
  Restore the same wallet and sync before importing. The file carries
  names, colours, cosigner labels, known addresses with marks, and labels
  and freezes for current coins. Unmatched entries are skipped. Existing
  freezes stay in place. Keep this file private and back up keys separately.
- Welcome and Settings → Network offer startup preferences and custom
  connections. Auto-sync defaults to off. The built-in Tor client can start
  before the first wallet request or be enabled for one session. Tor mode
  blocks external browsers, plaintext services, Elements RPC and external
  signing tools that cannot use this route. Returning to direct access
  requires an explicit choice during the session. Electrum servers
  use TLS and Payjoin relays use HTTPS. Restart the app to change servers
  or relays. Explicit environment variables take precedence.

### Repository

- **Engine templarlib v0.6.0, on bdk_wallet 3.** Both manifests take the
  engine from its `v0.6.0` tag, with the same features. The Bitcoin wallet
  now runs on `bdk_wallet` 3: each wallet keeps a SQLite file beside its old
  database folder (read once for the last shown addresses, so none is
  handed out twice), a Bitcoin sync no longer blocks other engine calls
  while it waits on the server, a sent transaction shows in the history at
  once, and the old Electrum TLS stack and its advisories are gone.
- **Engine templarlib v0.5.0, with payjoin.** Both manifests take the engine
  from its `v0.5.0` tag, and `crates/wallet-ffi` turns on its `payjoin`
  feature, so the app's payjoin send and receive run on the released engine
  with no local override.
- **Engine templarlib v0.2.0.** Both manifests take the engine from its
  `v0.2.0` tag (LWK 0.20, test servers, the native peg, the Liquid signing
  guards); the wallet builds from GitHub with no local override.
- **The engine moved out.** `templar-core` and `templarlib` now live in their
  own public repository, [templarlib](https://github.com/0xB4LdW1n/templarlib),
  with their own documentation. Until its first tag this repository reads it
  from a sibling `../templarlib` checkout, so the GitHub workflows cannot
  build until the manifests switch to the tagged release.
- **Reproducible Linux and Android builds.** The release builds the Linux
  bundle and the APKs in a container whose every input is pinned
  (`reproducible/Dockerfile`), rebuilds them on a second runner and publishes
  only when both builds agree (the APKs signature aside). Anyone can check a
  release with `scripts/repro_verify.sh <tag>`
  ([docs/build/REPRODUCIBLE.md](docs/build/REPRODUCIBLE.md)). The release key
  now signs in a separate, offline step with `apksigner`; no build code runs
  next to it.
- **CI fixed.** The golden tests (macOS-rendered images) carry a `golden` tag
  that CI on Ubuntu skips, and the macOS build finds cargo wherever rustup
  installed it.
- **The engine comes from its tag.** `apps/tui` and `crates/wallet-ffi` now
  take templarlib from its `v0.1.0` git tag (commit pinned in `Cargo.lock`),
  so a single clone builds and the GitHub workflows build again. The
  repository is now `0xB4LdW1n/templar-wallet`.
- **New layout.** The Flutter app moved from `src/templar_wallet` to
  `apps/gui`, the C ABI adapter from `src/wallet-ffi` to `crates/wallet-ffi`,
  and the terminal client (binary `templar`) from `crates/templar-tui` to
  `apps/tui`. `crates/wallet-ffi` turns on the library's `protocol` feature
  everywhere and keeps its own `hardware` feature (off on Android).
- **The local order book left.** The localhost LiquiDEX order book is now a
  Templar Protocol service and is no longer built here; the wallet only needs
  its address (`docs/guides/LOCAL_ORDERBOOK.md`).
- **Dual licence.** The wallet is licensed under `MIT OR Apache-2.0`
  (`LICENSE-MIT`, `LICENSE-APACHE`). The vendored `biometric_storage` plugin
  stays MIT; the bundled fonts keep the SIL Open Font License.
- **Docs reorganised.** Install guides are now `INSTALL.md` and
  `INSTALL.it.md` (the release bundles carry `INSTALL.md` as `README.md`);
  build guides for every platform are under `docs/build/`; the Android port
  notes became decision records in `docs/decisions/`; the Templar Protocol
  docs are one user guide and one connector guide; `docs/README.md` is the
  index.

### Entry screen

- **The ring and the register.** The wallet list is one card of two halves.
  On the right a row per wallet, led by a circle in the wallet's own colour
  round the glyph of its kind. On the left the wallet under the cursor: a
  ring that draws how it is held (one arc a key, the arcs a spend needs
  lit; a closed circle for a single key; a dashed one for a wallet that
  only watches), its chains, its fingerprint, when it was last opened, and
  **Open** in the wallet's colour. Opening runs a stroke round the ring and
  closes it once the wallet is open. The keys are the same: arrows, Enter,
  1–9. New wallet and Restore moved to the register's foot.

### Payjoin

- **Receive with Payjoin: the link arrives as one thing.** While the link is
  made, the code's frame is the well's own tone with a quiet field of dots,
  a ring of them brightening outward from the centre, and the accent's
  stroke running round it; no mark, no label and no Copy stand over a link
  that does not exist yet. When the link is there the frame turns white and
  the code comes in with its mark in one motion, then the link, Copy (and
  Share) and Cancel link, into places kept for them, so nothing moves. The
  Payjoin mark in the code is larger (its white disc a quarter of the
  code's side, still error correction level Q; checked to decode with the
  system's QR readers). Reduced motion shows the states without the motion.

### Wallet info

- **The keys as the wallet ring.** Wallet info opens on a **Keys** card with
  the entry screen's ring, large: one arc a key of a multisig, the arc of
  the key on this device lit in the wallet's colour, the quorum in its
  middle ("2 of 3 · Keys to spend"). Pointing at an arc — tapping it on a
  phone, or Tab and the arrows — names that key beside the ring: its name
  from the wallet's key labels, its fingerprint, its path; each arc has its
  own screen-reader label. A single key is the closed circle with its
  fingerprint; a watch-only wallet is the dashed track with the fingerprint
  it watches.

### Shell

- **Entering a wallet.** The wallet's plate in the sidebar and the phone
  header wears the circle of its row on the entry screen, in place of the
  corner dot, and draws it once as the wallet is entered — the circle the
  entry screen just closed. The accent settles from the one before into
  the wallet's colour instead of changing at a stroke. Not on a page
  change, not on a sync; skipped with motion reduced.
- **The sync's mark.** In place of the spinner, a stroke runs round the
  sync state's mark (sidebar foot, phone header) while a sync runs, in the
  wallet's colour; when the sync went through it closes the circle in
  green and settles into the green dot. A partial or failed sync does not
  close: it ends on its warning or error dot, as before.

### Coins

- **The selection as a counter.** The bar at the foot of the coin screen
  lays the picked coins out as notes in miniature, in the order they were
  picked, and counts what a spend of them would take: the figure counts
  from the old sum to the new one as a coin is picked or put back. A frozen
  coin (or one an open payjoin holds) is shown drained and left out of the
  sum, and the line says so. The title's line keeps saying what is on
  screen.
- **The privacy line.** When the coins picked sit on several addresses,
  one quiet line under the counter says so with the count ("These coins
  sit on 3 addresses; spending them together links them"), on the
  selection bar and on the consolidation bar alike. Frozen coins are not
  spent, so they link nothing and are not counted.
- **A consolidation drawn as a flow.** Its review draws the transaction
  the engine built: the coins on the left, the one new coin and the fee on
  the right, to scale, every figure from the engine's reading of it. With
  an amount or the fee unknown nothing is drawn. The sign flow takes an
  optional drawing for this (`showPsbtSignFlow(flowOf:)`); Send and
  Activity are unchanged. The mock bridge reads back the consolidation it
  built.
- **Keys on the coin screen** (desktop). The arrows move a cursor across
  the coins (on the wall left and right coin by coin, up and down address
  by address; in the list a row at a time), Space picks, F freezes or
  unfreezes, Enter opens the details, Esc clears the selection or leaves
  a consolidation. The keys are printed as keycaps at the page's foot. A
  frozen coin still cannot be picked into a consolidation.

### Test servers

- **Join a test server with one setting.** Settings › Network › Nodes and explorers ›
  Test server takes a Templar test server's URL; the engine reads the rest from
  the server and moves Liquid and Bitcoin onto the lab's regtest chains
  (`el1…`, `bcrt1…`) and the swap market onto its order book. Joining and
  leaving close the open wallet, so the app asks first and returns to the
  wallet list. **Check now** says whether the server still runs the chain
  the wallet joined; after a reset it offers **Re-join**. The swap market
  makes the same check once per session on first use. A network fixed by
  `TEMPLAR_LIQUID_NETWORK` is stated instead of failing. Guide:
  `docs/guides/TEST_SERVER.md`.
- **Nodes shows what is in use.** The Nodes card lists the Bitcoin, Liquid
  and order-book servers the engine reports, each with where it came from
  (test server, environment variable, built-in default).
- **The swap market follows the active book.** The order book's address
  comes from the engine instead of a hardcoded `127.0.0.1:3210`; the header
  names the test server (or the book) and the network; the book's admin
  dashboard, now a password-protected page, is linked only for a book on
  this computer. Publish refusals are explained by kind: rate limited (with
  when to retry), chain unreachable, already published, publishing
  disabled, rejected (with the book's reason), book unreachable.
- **Regtest wording.** The take flow names the chain it verifies against
  and broadcasts to instead of always "Liquid testnet"; the send
  confirmation, the send result, the receive share text, the dashboard and
  the regtest strip follow the active Bitcoin network; a regtest has no
  explorer links.

- **A lab wallet, coherently.** Joined to a test server the app is a
  regtest wallet for Bitcoin and Liquid: **Test coins** on the Dashboard
  (and on Receive for the coin on screen) asks the lab's faucet for BTC,
  L-BTC or its tokens and syncs once after the lab's next block; Peg shows
  the wallet's BTC and L-BTC beside the amount, explains an unfunded deposit
  and offers the faucet's coin beside it, and folds orders of another
  network or of the retired simulated provider under **Older orders**;
  LiquiDEX drops the testnet-only BTC ↔ Liquid routes, reads My swaps' two
  lists apart and never shows a raw order-book error; assets are named by
  the engine (the order book's registry for a token the wallet does not
  know) with the short asset id beside a name the wallet did not give;
  Issue needs no domain on a regtest and says whether the lab's order book
  named the token (with a retry); Loans and Settings › Templar Protocol
  open the lab's lending site; the Test server card lists what the lab
  provides. Every word, badge and link about the chain follows the active
  networks (new-wallet network cards, About, explorers, the payment link's
  `liquidregtest:` scheme).
- **Token amounts in their own units.** New offer, Create exact coin, Issue,
  Reissue and Burn take `100.00` of a precision-2 token instead of base
  units, refuse extra decimals, and show the base-unit figure that is
  signed; Issue, Reissue and Burn now ask for the app password before
  signing.

### Peg

- **The peg is real.** The simulated provider is retired. On a joined test
  server's regtest the Peg screen runs the native Elements peg: start a
  peg-in, pay its Bitcoin deposit address with **Fund from this wallet** (or
  from anywhere), wait for its confirmations (shown n of m), then **Claim**
  the L-BTC; or start a peg-out, **Fund** it, and the test server's
  federation pays the BTC. Fund and Claim are the only signing steps, each
  behind a confirmation of what will be signed and the app password. On
  Liquid testnet the provider is SideSwap's custodial swap service, said
  plainly (and that the receive address goes to SideSwap) before an order
  is opened. Elsewhere the screen says why there is no peg. Peg refusals
  are explained by kind (not ready, expired, proof rejected, unavailable);
  orders of the retired simulated provider stay listed, labelled as such.
  Activity names peg transactions. Guide: `docs/guides/TEST_SERVER.md`.

### Multisig

- **The signatures as the wallet ring.** Co-signing a transaction and the
  **Co-signatures needed** sheet draw the entry screen's ring beside the
  state: one arc a key the engine named, lit in the wallet's colour once that
  key has signed, the count in its middle ("1 of 2 signed") and what the arcs
  are under the state ("3 keys · 2 signatures needed"). An arc fills as its
  key's seal stamps; each key keeps its arc, in the wallet's own key order,
  whatever order the transaction lists its signers in. The row of seals
  beside the state is gone where the ring stands; the seals stay on the
  signer rows. A copy that names no keys keeps the seals.
- **Signing with a device no longer depends on a key's label.** The
  **Co-signatures needed** sheet offers **Sign with USB hardware wallet**
  whenever the quorum is not met and a key this app does not hold is still to
  sign. It used to appear only for keys flagged **USB hardware wallet** in
  their label, so a wallet whose keys were named by hand, or imported, had no
  way to connect a Ledger or a Jade from the sheet. The connect gate still
  accepts only this wallet's keys, by fingerprint, and the button stays for
  the next device until the quorum is met. The label switch now only marks a
  key with the USB glyph.

### Hardware wallets

- **The address check before signing is one step.** The dialog shows the
  wallet's address for as long as the device displays it, so the two can be
  compared; confirming on the device goes straight on to signing. Before, the
  address only appeared in the app after the device had already been
  confirmed. A device that reports another address than the wallet's stops
  the flow: nothing is signed.

### Dashboard

- **One card for the two chains.** The Bitcoin card and the Liquid card
  under the chart are now one: a ring splits the balance between Bitcoin
  and Liquid, each in its own colour, beside one ledger — the two chains,
  Liquid's tokens and Loans under Liquid, then the latest activity of both.
  Pointing at a slice or a chain previews it; a click pins it and narrows
  the activity to that chain. A phone shows the ring over its two lists.
- **The card says what is happening.** A chain with a payment still
  unconfirmed breathes and says how many are pending; a balance that
  changed since the last visit says by how much; funds that arrive while
  the Dashboard is open count up to the new balance; a chain that holds
  nothing offers **Receive**, which opens on that chain. The last-visit
  figures are balances kept on this device only and are deleted with the
  wallet.
- **The balance counts, and says what changed since you last opened.**
  After a sync that changes it, the figure counts from the old balance to
  the new one — a whole figure at every step, in fiat or in coin, never
  under the privacy eye or with reduced motion. Under it one quiet line:
  "Since you last opened: +0.00500000 BTC, 2 payments" — the difference from
  what the engine said at the last visit, and the payments it lists that it
  did not list then (a transfer to yourself and a fee bump's second
  transaction are not counted; no count where it cannot be worked out). The
  chain rows keep their own "since your last visit" only when it says more
  than the hero: both chains moved, or the whole cannot be stated. The
  txids are kept on this device only and are deleted with the wallet.
- **Read the chart back.** Point at the chart — press and drag sideways on a
  phone, or use the arrow keys once it has focus — and a hairline and a dot
  stand on the chart's own sample at that date while the figure becomes the
  balance then, its date under it. Leaving the chart, lifting the finger or
  Escape gives the figure back to now. The read-out that sat in the controls
  row (desktop) or inside the chart (phone) is gone: the figure is the
  read-out. Liquid's chart reads back the same way.
- **Liquid's ring and its assets light together.** On the Liquid page the
  pointer (or the focus) on an asset's row lights its part of the ring, and
  a part chosen on the ring lights its row; a tap on the ring pins it, on a
  phone too. An asset with no price is now a short dashed mark outside the
  ring — every mark the same length, so none claims a share — and pointed
  at, the ring names it, its amount and "No price".

### Activity

- **A payment you watch confirm closes.** When a sync brings the first
  confirmation of a payment that Activity was showing as pending, its
  breathing orange edge draws itself closed in green, once, where the row
  stood; then the row fades and rises into its day group. Only for a row
  that was on screen as pending: nothing plays on opening the page, on a
  rebuild or for rows confirmed already, and nothing under reduced motion.
- **How deep a payment sits.** A transaction one to five blocks deep shows a
  small ring of six in its status, one sixth lit per confirmation the engine
  counts; from six on the ring is gone. The detail reads "3 of 6
  confirmations" beside the same ring. Operations and Liquid legs, which
  have no count of their own, draw none.
- **The privacy eye rolls the figures.** Hiding amounts no longer snaps
  them to bullets: each figure rolls out of its line, one character after
  another, as the bullets roll in, and back when they are shown again. At
  rest an amount is the same plain text as before; reduced motion snaps.
- **A Liquid transaction is one row.** Sending a token listed two rows with
  one txid — the token, and "Sent 33 sats" of L-BTC that was the network fee.
  Activity now folds the rows of one transaction into one: it leads with what
  was moved, shows the fee under the amount when it was paid in another asset,
  and lists any other asset the transaction moved beside it. A transaction
  that gave one asset and took another reads **Swap**. The detail has the
  same figures (**Network fee**, **Also received** / **Also sent**).

### Templar Protocol

- **Loans**, a destination beside the Dashboard (a carousel tab on a phone):
  the wallet's loans as the connected site reports them through the v1.1
  portfolio read (`GET /connector/portfolio`) — role, state, the site's next
  step, the term as a time bar with the due estimate, owed / principal /
  collateral / interest / Templar fee — plus the wallet's own offers and the
  closed loans under an expander. **Sign now** opens a pending signing
  request in the app itself; **Refresh** asks the site again, and the page
  refreshes by itself after every signature answered for that site. A revoked
  token (`401`) is dropped and the page says «Reconnect to see your loans»;
  rate limits and a site that is offline keep the last answer on screen with
  the reason.
- **Open on Templar Protocol**, from a loan card or the Loans header: the
  wallet asks the site for a one-time link (`POST /connector/open`) and
  opens it in the browser, which lands on the loan already signed in as
  this wallet. The token stays in the request header; the link is single
  use and expires in two minutes; an expired token or an offline site is
  explained in words.
- The connect answer's `portfolio` object (URL + bearer token) is kept with
  the connected site; sites connected by 0.1.0 have none and say so.
  «Forget» on a site with a token also revokes it on the site
  (`DELETE /connector/portfolio`).
- Loans is **opt-in in the navigation**: off by default, switched on from
  Settings › Templar Protocol («Show Loans in the menu») or with the small
  checkbox a `templar://connect` offers; the page stays reachable from
  Settings and the dashboard either way. Settings › Templar Protocol leads
  with the Loans shortcut and that switch; «How it works» is folded under
  an expander. The desktop dashboard's Liquid panel row now opens Loans.
- The Loans page opens with four stat tiles (active, to sign, offers,
  closed); each loan card carries a role glyph, a term ring and a flow strip
  (collateral → escrow, principal → borrower, repayment → lender) beside the
  time bar and the amounts.
- **The signing request screen is rebuilt** for every action: a header with
  the action's glyph, loan and role; «What changes for this wallet» — the net
  change per asset the engine computed from its own unblinding, green in and
  amber out; «Where the money goes» — every output as a flow with a glyph for
  its destination (this wallet, the loan escrow, someone else, the fee); the
  site's own lines to compare; and the raw inputs/outputs, request ids and
  escrow contract under a «Technical details» fold. Connect shows the share
  as a picture (what leaves, what never does). The engine's `inspect_pset`
  gains `net_change_lines` (ticker and formatted amount per asset).
- **The wallet is always asked for.** A request from a site no longer picks
  the open or preferred wallet by itself: the chooser leads with the wallet
  this device connected to that site («Connected to this site»), then the
  preferred and the open one, lists the rest with the reason they cannot
  take part, and the review offers «Change wallet». Fixes signing with two
  sites, each knowing a different wallet, from one machine.
- **Proof of key** (contract §9). A v1.1 connect carries a `challenge`; the
  wallet builds the check PSET from it and its loan key (one input on
  `sha256("templar-proof" ‖ challenge)`, an explicit 0 L-BTC coin to the
  key at `/0/0`, `OP_RETURN(challenge)`, fee 0 — it can never be broadcast),
  signs it with the escrow key and sends it as `proof`, so reconnecting the
  same wallet re-attaches its loans in one step and gets the portfolio token
  back. A `templar://sign` request with action `proof` gets a dedicated
  review: the challenge line verbatim, the site origin, the expiry and «This
  signature never moves funds»; the engine recomputes the check and the
  screen refuses anything that is not byte-for-byte that check for this
  wallet's key. New FFI ops `protocol_check_pset` and
  `protocol_is_check_pset`; templar-core gains `check_pset`,
  `check_pset_shape` / `is_check_pset` and `verify_check_signature`.
- A Jade-backed wallet can now connect: its BIP87 account
  (`[fp/87h/1h/0h]tpub…`) is offered as the loan key, which the site
  accepts. Proving the key through a Jade is not supported yet (the check
  needs a zero-value input untested on the device); every proof route says
  so and the site falls back to a signing request.

### Security

- **Sign with the fingerprint on Android.** With fingerprint unlock on,
  every password confirmation on Android — signing, sharing wallet data,
  revealing the seed or a private key — offers the fingerprint too, as
  Touch ID already did on the Mac. The prompt asks for an explicit confirm
  on a face sensor; the sealed key keeps its class-3 check on every use and
  is proven by the engine (`verify_vault_key`). It is on once fingerprint
  unlock is on; Settings › "Also confirm with fingerprint" turns it off. The
  password always works too (decision 0006, amended).
- **The password says which wallet it confirms for.** The confirmation
  before every signature and every sharing of wallet data, and the one
  before a recovery phrase or private key is shown, now open with the
  wallet's own circle round the glyph of its kind (the entry screen's mark),
  its name, how its keys are held and its key fingerprint — the registry's,
  as the entry screen prints it; none where it gives none. The lock icon
  gave it its place.
- **Co-signing asks for the app password.** On the co-sign page, signing
  with the key stored on this computer or phone went straight to the engine;
  it now passes the same confirmation as every other signature (password, or
  the fingerprint where that is on). A cancelled confirmation signs nothing.
  Signing with a USB device is unchanged: the device confirms on its screen.

## [0.1.0] — 2026-09-24

The first public release. Testnet only: Bitcoin testnet and Liquid testnet,
plus a local Liquid regtest for development. Mainnet is refused by design.

### Wallets

- Software single-sig (BIP84) with Bitcoin and, optionally, Liquid from the
  same recovery phrase.
- Multisig on Bitcoin (P2WSH, BIP48 keys) and Liquid (BIP87 keys, shared
  blinding key), created in a guided wizard; keys from this device, other
  devices, hardware wallets or QR.
- Miniscript policy wallets from templates or a policy builder: timelocks,
  hashlocks, thresholds, AND/OR.
- Watch-only wallets from descriptors, hardware wallets (Ledger and Jade over
  USB, Trezor / Coldcard / KeepKey / BitBox through HWI on Windows and Linux)
  and air-gapped signing over animated QR (BC-UR).

### Security

- Recovery phrases are sealed in a vault (Argon2id + XChaCha20-Poly1305)
  behind an app password; nothing secret is written in the clear.
- Touch ID on macOS and fingerprint unlock on Android; auto-lock after a
  chosen idle time; the password (or Touch ID) is asked again before a send
  is signed and before the recovery phrase is shown.
- Co-signing refuses a transaction whose amounts it cannot prove: Bitcoin
  inputs without consistent previous outputs, Liquid outputs whose blinded
  amounts do not open.
- Fee rates are held to 0.1–1000 sat/vB, absurd fees are refused, every
  Bitcoin transaction signals RBF.

### Coin control

- The UTXO screen shows every coin as a banknote or a row, sized by its share
  of the asset's holdings, with labels, details and a link to the explorer.
- **Freeze coins**: select them and press Freeze, or use the button in a
  coin's details. A frozen coin stays in the balance, but the engine never
  spends it — automatic selection and MAX leave it out, the send wizard's
  picker shows it locked, consolidation skips it, and a PSBT or PSET that
  would spend it (even one built by a co-signer or a protocol site) is
  refused before signing. On Liquid, a payment that moves an asset other
  than L-BTC cannot leave coins out yet, so it is refused with the reason
  instead. Unfreeze the same way.
- Consolidation of Bitcoin coins, reviewed and signed like any other
  transaction; incoming coins show as pending until they confirm.

### Everything else

- Guided send (several recipients, MAX, fee presets, manual inputs) and
  receive with BIP21 payment requests; activity and a portfolio chart.
- PSBT / PSET co-signing: import by paste, file or camera, inspect what the
  transaction does, sign, merge co-signers' copies, broadcast.
- Liquid assets: issuance, reissuance and burn on testnet; LiquiDEX swaps;
  peg-in / peg-out against a simulated provider.
- Templar Protocol connector: `templar://` links let a Templar Protocol site
  ask this wallet to connect or sign a loan transaction, which the wallet
  shows next to its own reading of it and signs only after you confirm.
- macOS, Windows (installer and portable zip), Linux and Android builds,
  published by CI with fixed download links.
