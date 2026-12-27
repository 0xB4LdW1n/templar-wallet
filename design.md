# Design — Templar Wallet

The rules every screen is held to. Read this before changing a pixel. The
tokens named here live in `apps/gui/lib/theme/`; the widgets that carry them
live in `apps/gui/lib/shared/widgets/`.

## The direction

- **Product.** A Bitcoin and Liquid test-network wallet for people who hold
  coins under Miniscript policies — one key, several keys, a hardware device,
  an air-gapped signer — and who sign Templar Protocol loans with it.
- **Character.** Guarded, exact, a little ceremonial.
- **World.** A treasury's ledger room: iron, ink, and one red seal. The
  surfaces are iron-grey, the text is ink, and the only red in the room is
  wax.
- **Moments.** A few places carry the richness, and nothing else does:
  the balance and its chart (Dashboard, and Liquid's own smaller one with
  the split of its assets), the split of the balance between the two chains
  and the ledger they share (Dashboard), the coins as physical notes kept in
  the cards
  of their addresses (UTXOs), the flow of a transaction from inputs to
  outputs (Send review, a fee bump's before and after), and the wallets as
  a ring and a register on the entry screen.
- **Signature.** The seal — the Templar cross in a ring (`SealMark`). It is
  stamped once per collected signature and nowhere else.

Test for any new element: *does it state a fact about the user's coins, or
does it help them reach one?* If neither, it does not ship.

## Surfaces

One neutral ramp, "iron": graphite with a breath of cool in it. Four steps
and never a fifth.

| Step | Token | Dark | Light | Used for |
| --- | --- | --- | --- | --- |
| Chrome | `AppScheme.chrome` | `#0E0F11` | `#EFEFF1` | sidebar, phone tab bar |
| Page | `AppScheme.canvas` | `#131416` | `#F5F5F6` | every page; also `well` |
| Card | `AppScheme.panel` | `#18191C` | `#FFFFFF` | cards, dialogs, sheets |
| Raised | `AppScheme.panelInset` | `#222327` | `#EDEEF0` | fields, glyph tiles, secondary buttons, the selected thing |

- **Depth is a step and a hairline.** `AppScheme.edge` (ink at 8%) around
  every card and between rows; `edgeStrong` for a control's outline. No
  shadow on dark. On light, cards carry `panelShadow` (a whisper). Only what
  floats over the page — dialog, sheet, menu, tooltip — takes `floatShadow`.
- **A recess is the page tone.** Inside a card, the track of a segmented
  control and the box an address is printed in use `AppScheme.well`.
- **Rows, not a card each.** Repeated things (assets, activity, settings,
  coins in a list) sit in ONE card, separated by hairlines inset past the
  icon column (`ListCard` / `ListRow`). One exception: the addresses that
  hold coins are a card each (`AddressCards`), because an address is a
  container of coins, not a row.
- **No gradients, no glass, no glow.** No blur, no translucent panel, no
  radial wash, no coloured shadow. The single gradient in the app is the
  area under a chart line, which encodes data. A coloured edge or a washed
  fill exists only where the colour is data (see "Colour as data").
- **Selection is a surface step**, not a colour, and the primary ink. On a
  card it is `AppScheme.selected` with an `edgeStrong` edge (a chip, a chosen
  option, a selected table row). On the page, the chrome or a well it is
  `AppScheme.thumb` (a nav row, a segment, the current tab) — the same raised
  step on dark, white on light, where those grounds are already grey.

## Ink

Three roles. Styles in `AppTypography` carry no colour; the caller picks one.

- `ink` — what is read: titles, figures, row titles, values.
- `inkSecondary` — what supports it: body copy, row subtitles, keys in a
  key/value row, icons.
- `inkFaint` — meta only: captions, units, timestamps, placeholders. It sits
  near 4.5:1, so never body text.

## The accent

Templar crimson `#C1121F` (`AppColors.accentDefault`, re-tinted per wallet;
read it as `AppScheme.accent`, with `onAccent` for ink on top of it).

- **One filled accent control per screen** — the thing the screen exists
  for (`PrimaryButton`). Everything beside it is neutral. On the entry
  screen no wallet is open yet, so that control — Open — is filled with
  the colour of the wallet it opens (`PrimaryButton.tint`, ink from
  `AppColors.inkOn`): the colour the accent is about to be. Nowhere else
  is a button tinted.
- Beyond that button the accent is a **mark**, never an area: the wax on
  the page. It is small, it is the user's, and it says one of four things.
  - *You are here.* A 1 px border (`CurrentMark`) round the raised surface
    of the current destination — the sidebar row, the Settings section, the
    current tab's pill on a phone; the current segment of a wizard's steps.
  - *You chose this.* The dot of the chosen radio, the tick of a checkbox,
    the check on a picked coin.
  - *You are typing here.* The caret and the text selection.
  - *This is yours.* The circle of the wallet's colour round its glyph —
    on its row on the entry screen and on its plate in the shell
    (`WalletPlate`, the same mark) —, the seal of a signature, this
    wallet's key on a key ring (`KeyRingMark`).
    The same circle opens every password confirmation
    (`SigningWalletLine`): the wallet that signs, or whose secret is shown.
- In data it is two things more: the Dashboard chart's line, and the
  recipient of a transaction's flow.
- **It is also the colour of small glyphs** (`AppScheme.accentGlyph`): the
  icon of a secondary or ghost button, the icon of the current destination
  (sidebar row, Settings section, phone tab), an icon control under the
  pointer, a spinner, the stroke running round a sync's mark, the arrow
  of a section's link. A glyph, never its
  label: the words beside it stay ink. `accentGlyph` is the accent itself
  where it stands 3:1 clear of the raised surface and is otherwise lifted
  (dark) or deepened (light) just far enough to — still the wallet's own
  colour, still short of the danger red.
- Two more places say *you chose this* with it, the same 1 px border: the
  outline of a chosen chip and the chosen segment of a segmented control.
- Every mark reads `AppScheme.accent` or `accentGlyph`, so the colour a
  wallet is given in Settings › Appearance moves all of them at once.
- **A mark is never the only sign.** The current row is also a surface step
  and the primary ink; a ticked box is also a tick; a chosen chip is also a
  surface step. Take the colour away and the screen still reads.
- **Never accent text, and never an accent ring on a field.** Links and
  text actions are ink; a red outline around a field reads as an error. The
  only accent outline is the 1 px border of the current or chosen item
  above, always on the raised surface with the primary ink.
- **A switch that is on is ink**, not the accent: a column of red switches
  reads as a column of alarms.
- **Focus is neutral** (`AppScheme.focus`). A red ring around a field reads
  as an error.
- `danger` is a different, brighter red and is only ever loss: delete, burn,
  failed, an invalid field. Never darken it toward the accent. A destructive
  control also carries a verb and, where there is room, an icon.
- `success` and `warning` carry meaning only, as a 6 px dot or as the ink of
  a short status. Never a filled pill, never a tinted panel. `success` is
  also the check a copy turns into, a step that landed, the live edge
  closed once a signature or a broadcast landed, or a payment confirmed
  while the user watched (while it runs, the edge is the accent), and the
  circle a sync's mark closes when the sync went through; `pending` —
  orange, apart from the warning's amber — is a wait: the dot of a pending
  status and the breathing edge of its row (see "Motion").
- Chains own a hue for identification only — Bitcoin orange, Liquid teal —
  and it appears on the asset's glyph (`AssetLogo`, also the chain's logo
  in a `ChainSwitch`), as a 6 px dot beside a network name, as the line
  of Liquid's own balance chart, and as the chain's slice of the Dashboard's
  split. Never a title colour, a border, or a card fill.

## Colour as data

The chrome is iron. Colour comes back only where it states a fact the user
would otherwise have to read, and then it is a tool, not a decoration.

- **The palette** is `AppScheme`'s data hues — `hueSlate`, `hueTeal`,
  `hueBlue`, `hueViolet`, `hueGold`, `hueRose`, with the chain hues and the
  accent. No other colour, and none defined in a screen.
- **How it is applied**, always the same three ways: a washed fill
  (`AppScheme.wash(hue)`, a few percent over the card), a hairline in the
  hue (`AppScheme.washEdge(hue)`), and a short word or a glyph in the hue.
  Figures, addresses and titles stay ink. Never a saturated slab, never a
  gradient, never a glow.
- **Where**, and nowhere else:
  - *The flow of a transaction.* An input wears its chain's hue, the
    recipient the accent, change `flowChange` (it comes back), the fee
    `flowFee` (it is gone). The curve into or out of a box takes the box's
    hue.
  - *A coin's size tier.* Dust slate, small teal, big blue, huge violet,
    whale gold — on the note's edge, its engraving and its tier word; in a
    list, on the coin's miniature note and its share meter.
  - *A chart's slices.* `AppScheme.series`, in its fixed order; a chain's
    own coin keeps the chain hue.
  - *A wallet's own colour*, the one picked in Settings: on the entry
    screen the circle round its glyph, the lit arcs of its ring and the
    fill of Open; the accent once it is open.
  - *An address's own colour.* Grey (`hueSlate`,
    `AddressLabelStore.greyHue`) until the user picks a hue with its label
    (`AddressLabelStore`, the tag hues of `AppScheme.series`; grey leads
    the picker and picking it is picking nothing), so colour on an address
    always means someone chose it. It is the fill and hairline of the
    address's label tag (`AddressTag`) and the square that leads the
    address (`AddressSwatch`) — in the head of its card wherever coins are
    kept under their address (the coin wall, a phone's coin list, Send's
    coin picker) and before it in the coin list. A mark, never an area: no
    band, edge or fill of the card is in it. The same address is the same
    colour on Receive, in the coin list, in Send's own-address picker — and
    two coins that share an address visibly share it.
  - *A fee bump.* Yellow (`AppScheme.boost`, the fee's amber brightened
    into a signal): the double bolt of "Speed up" (`DoubleBolt`), the bolt
    that marks a row whose fee was raised, and — the one filled use — the
    "Sped up" state that takes the button's place once it was, with a green
    tick (`SpedUpButton`). It is a state, not a second primary: it opens
    the detail, it does not act.
- A colour never stands alone: the word, the glyph or the position says the
  same thing, so the screen reads in greyscale.
- **What a thing is, is not a colour.** A payment, a loan, a swap and a peg
  are told apart in Activity by their glyph and their title; all four sit
  on the same iron tile.

## Type

IBM Plex Sans for the interface; IBM Plex Mono for what a user compares
character by character (addresses, txids, fingerprints, descriptors) and for
small meta. Both are vendored in `apps/gui/assets/fonts/`.

- **Two weights: 400 and 500.** Nothing is bold. Hierarchy is size and ink.
- **Sentence case everywhere.** No uppercase labels, no letter-spacing on
  anything under 40 px. `Wallet info`, `Total balance`, `Step 2 of 6`.
- **Use the tokens**; no `fontSize:` literal outside `app_typography.dart`.

| Token | Size / line | Use |
| --- | --- | --- |
| `balanceHero` | 44 / 48, 500 | the balance, once |
| `displayTitle` | 32 / 36, 500 | headline of a pre-wallet screen |
| `pageTitle` | 28 / 32, 500 | the page's name, once per screen |
| `balanceLarge` | 28 / 32, 500 | a card's lead figure |
| `balanceMedium`, `numericLarge` | 20 / 28, 500 | a secondary figure |
| `sectionTitle` | 16 / 24, 500 | a card or section title |
| `bodyLarge` | 16 / 24 | phone body, phone fields |
| `body` | 14 / 20 | body, row titles |
| `numeric` | 14 / 20, 500 | an amount in a row |
| `button` | 14 / 20, 500 | button labels (`buttonOf` on a phone: 16) |
| `caption`, `bodySmall`, `numericSmall` | 13 / 20 | row subtitles, help text |
| `label` | 13 / 20, 500 | a key, a control's label |
| `eyebrow` | 12 / 16, 500 | the label that names a block |
| `mono` / `monoSmall` | 13 / 20, 12 / 16 | hashes, addresses, meta |

- **Figures are tabular** (every `balance*` / `numeric*` token is) and use
  one format per screen. Sats are grouped (`1,734,567 sats`), BTC has eight
  decimals (`0.01734567 BTC`), fiat has two (`€1,183.20`). A balance is never
  abbreviated to `1.18k`: this is someone's money.
- **A figure is big and its unit is quiet**: the number in `ink`, the unit
  beside it one size down in `inkFaint`.
- A change says what it compares to: `+30.5% in 30 days`.
- Never two competing headlines on one screen.

## Space

Everything sits on a 4 px grid: `AppSpacing.xs` 4, `sm` 8, `md` 12, `lg` 16,
`xl` 24, `xxl` 32, `xxxl` 48, `huge` 64. No `+ 2`, no `- 1`, no literal 5, 7,
9, 10, 14, 18. (2 px is allowed for a nudge inside a small control.)

- Space shows grouping: less inside a group than between two of them.
  A label sits 8 above its block and 24–32 below the previous block.
- Same thing, same size: every row in a list one height, every card in a
  row one padding.
- Page padding `AppSpacing.pagePadding(context)` (32 desktop, 16 phone).
  Cards pad 20 (`cardPadding`), compact ones 16.
- A page's content column is capped (`contentMaxWidth` 1200) and a form or
  wizard step is one readable column (`formMaxWidth` 640), aligned the same
  way on every step.
- Icons sit in one column, labels start on one line, amounts align right in
  one column.

## Shape

Radius by size; nested radii add up (inner = outer − padding, floor 4).

| Token | px | Use |
| --- | --- | --- |
| `radiusXs` | 4 | tags, keycaps |
| `radiusSm` | 6 | chips |
| `radiusMd` | 8 | buttons, fields, rows |
| `radiusLg` | 12 | cards |
| `radiusXl` | 16 | the hero, dialogs, sheets |

Not everything is a pill: `999` is for a status dot and nothing else.

## Icons

Material Symbols, the **outlined** variant (`Icons.*_outlined`; the plain
name only when no outlined form exists). One size in chrome —
`AppSpacing.icon` (18), `iconSmall` (16) inside a small control, 22 in the
phone's tab bar — and the colour of its text role, normally `inkSecondary`.
An icon never gets a colour of its own, except a status dot, an asset's
glyph, and the accent's glyphs ("The accent": a neutral button's icon, the
current destination's, a control under the pointer). Drop the icon that
adds nothing: not every card title needs one.

Icons in lists are a `ListIconTile`: a `panelInset` tile with the glyph in
`inkSecondary`.

Templar Protocol's icon is the Templar cross (`CrossGlyph`): the bare mark,
no ring, drawn at an icon's size in the ink of its row like any other icon.
The ring is what makes it a seal; without it the cross says "Templar", not
"signed".

## Copy

- The title names the context: the page, the wallet, the period. No
  greeting, no subtitle that restates the title.
- Short labels. `Search`, not `Search by txid or note...`.
- No exclamation marks. `Copied`, not `Copied!`.
- Headlines, labels, buttons, captions and row subtitles end without a
  period. Only a paragraph of several sentences keeps its periods.
- No hype, no badge that is not a fact (`Easiest`, `Safest`, `New`).
- Never "this computer" on a phone, never "verified" for something the app
  has not verified, never a number the engine did not give us presented as
  if it had.
- The product name is "Templar Protocol"; its network status, when stated:
  "Today the protocol runs on a test regtest; in beta it will run on a
  server of ours; then Liquid mainnet."

## Controls

Desktop metrics; the phone's follow below.

- **Buttons** (`buttons.dart`) — 36 tall, radius 8, 16 side padding, label
  `button`, optional 16 px icon 8 from the label. `large: true` is the
  screen's lead and nothing else — Send and Receive on the Dashboard, Open
  on the entry screen (on a phone, where a row opens its wallet, Restore
  and New wallet): 48 tall, radius 12, label 16, an 18 px icon, and one
  minimum width so a pair is the same size.
  `PrimaryButton`: accent fill, `onAccent` ink. `SecondaryButton`:
  `panelInset` with a hairline. `GhostButton`: bare text, a hover surface.
  `DangerButton`: the secondary surface with danger ink and a danger
  hairline. The icon of a secondary or ghost button is drawn in
  `accentGlyph` — the label stays ink — and a secondary button's outline
  takes it under the pointer. Hover is a state layer, press is a 0.98
  scale, keyboard focus is a 2 px `focus` ring. Nothing glows.
- **Fields** — 44 tall, `panelInset` fill, hairline, radius 8; focus is a
  1.5 px `focus` border; error is `danger`. A field's label is an `eyebrow`
  above it, never floating inside.
- **Segmented control** (`SegmentedSwitch`, `ChainSwitch`) — a `well` track
  with a hairline, 2 px inner padding, radius 12; segments 34 tall (40 on a
  phone), 14 px labels; the chosen segment is `thumb`, radius 10, primary
  ink, inside the accent's 1 px border (`CurrentMark`); the others
  `inkSecondary`. 40 tall on desktop. A chain's segment leads with its
  20 px logo (`AssetLogo`), whether chosen or not.
- **Chip** (`ChoiceTile`) — 32 tall outline; selected is the raised surface
  with its outline in the accent.
- **Option card** (`SelectableOptionCard`, `ChoiceList`) — a card with a
  radio. Selected: `edgeStrong` border, the radio's dot in the accent.
  Never a filled slab.
- **Switch, checkbox, radio** — a switch that is on is the ink. A ticked
  checkbox is the accent with the tick in `onAccent`; a chosen radio is an
  ink ring around a dot in the accent.
- **Tag** (`QuietTag`, `TagChip`, `StatusBadge`, `AssetBadge`) — quiet text:
  `monoSmall` or `eyebrow` in `inkSecondary` on `panelInset`, radius 4, 2×6
  padding. A status is a 6 px dot and a word. No coloured fill, no outline
  in a colour — with one exception, the tag whose colour is data:
- **Address tag** (`AddressTag`) — the label of an address as a small
  rectangle: the address's own hue as a washed fill and a hairline, the
  label in `eyebrow` and the primary ink, radius 4. It is its own editor
  (the label prompt, which also picks the hue from six swatches). An
  address with no label shows a dashed "add label" tag in its place where
  labelling is the point (Receive), so the possibility is on screen.
- **Banner** (`InfoBanner`, `WarningBanner`, `DangerBanner`) — `panelInset`,
  radius 8, a 16 px icon in the status colour, text in `ink`. No tinted
  background.
- **Card** (`SectionCard`, `FormCard`, `SummaryCard`, `PlainCard`) — `panel`,
  hairline, radius 12, padding 20; the title is `sectionTitle`, with 16
  between it and the content. No tinted header strip. A card may lead its
  title with one mark that says what it is about — the key ring on a card
  about a multisig, the chain's glyph on a card about one chain (Wallet
  info's Bitcoin and Liquid descriptors) — never with an icon that only
  fills the space.
- **Dialog / sheet** (`AppDialog`, `PromptDialog`, `AppSheet`) — solid
  `panel`, radius 16, hairline, `floatShadow`, over `AppScheme.scrim`. Open
  them with `showAppDialog`: a phone gets a sheet where the desktop gets a
  dialog, with its actions stacked full width and the primary on top. A
  dialog is as wide as a transaction's detail (480 of content) unless it
  shows two things side by side (`maxWidth`); a list inside one scrolls in
  its own card instead of growing the window ("Use my own address"). Its
  edge can be live (`edge`, see "Motion").
  A password confirmation says which wallet it is for, before anything
  else under its title: one line (`SigningWalletLine`) — the wallet's
  circle round the glyph of its kind (40 px, 44 on a phone), its name in
  ink, and under it how its keys are held and its fingerprint in mono, the
  registry's or none. The circle is the dialog's one lead mark, so no lock
  beside the title; it is simply there, never drawn round. The second line
  is held open while the registry answers, so the field never moves.
- **Page header** (`PageHeader`) — the page's name in `pageTitle`, actions
  on the right, 24 below it. One optional line of meta under the title.
- **Steps** (`StepHeader`, `StepFlowScaffold`) — `Step 2 of 6` as an
  `eyebrow` with a row of thin segments under it (done in `ink`, the current
  one in the accent, the rest in `edgeStrong`), then the step's question as
  the title. No numbered circles. One column, the same width on every step.
- **Code box** (`CodeBox`, `CopyRow`, `DataWell`) — a `well` with a hairline,
  radius 8, `mono` in `ink`; copy and QR are icon buttons at its edge. Copy
  turns into a check for a moment.
  Activity flags a payjoin, sent or received, with the mark and the word
  in the accent.
- **Payjoin window** (`PayjoinReceiveWindow`) — "Use Payjoin" on Bitcoin
  Receive (shown once Payjoin receive is on in Settings › Advanced, or
  while a link of the wallet is still out) asks the password once and
  opens the link's own window, a sheet on a phone. Its stage is one
  rectangle, a `well` with a hairline, radius 12. While the link waits it
  holds the QR (correction level Q; the Payjoin mark at 21 % of the code's
  side on a white disc a quarter of it across, no plate on the code's
  white — about 5 % of the code; it grazes at most 6 code words of any
  block, where Q rebuilds 10 to 15), the whole link in
  `monoSmall` — the address in it in `ink`, the rest in `inkSecondary` —
  and Copy (Share too on a phone). The code and its mark are one thing:
  never a mark without a code. While the link is made the code's frame is
  the well's own tone and holds the code's loading — a field of faint ink
  dots where a soft ring brightens outward from the centre, again and
  again — with the working edge running round it; no label, no Copy, no
  Cancel link over a link that does not exist yet, their places kept, and
  under the stage what the link is made to ask for. When the link is there
  the frame turns white, the loading and the edge fade, and the code comes
  in with its mark in one motion (a fade and a slight scale); a beat later
  the link and its buttons fade in, rising a few pixels, into their kept
  places, so the window does not change size. Once the payer pays, the
  code fades and shrinks a little and the same rectangle shows the
  payment going through: the steps (`PhaseSteps`), a seal stamped for
  each signature — yours on the
  coin added, the payer's when they sign again — and the payjoin drawn to
  scale (`TxFlowDiagram`, compact, both columns even on a phone), the
  place of your coin dashed until it is added; then the rectangle folds to
  its new height. Under it, where the session stands in one line, what the
  link asks for and how long it lives. Receive's own QR, Copy and Share
  stay on the address or the request. "Hide" keeps the link out: the
  button breathes in `pending` with one line under it and opens the same
  window again, without the password. "Cancel link" while nobody paid;
  after, receiving the payment the normal way is asked first.
  A payment that lands while its window is not open is told once on
  whatever page is open: a notice at the foot of the page — the mark,
  "Received with Payjoin", the figure (masked like every holding), "View"
  to its row in Activity — gone by itself after a few seconds. Inside the
  app only, never a system notification.

## Navigation

- **Desktop**: a sidebar 264 wide on `chrome`. The wallet switcher at the
  top: the wallet's plate — the glyph of its kind in the circle of its
  colour, the mark of its row on the entry screen — its name and kind; rows 40 tall, radius 8, 2 apart, a 20 px icon and the label (15 px)
  on one line; group labels are `eyebrow` in `inkFaint`, 24 above and 8
  below. The current row is `thumb` with the primary ink inside the
  `CurrentMark` border. Sync state and the network sit at the
  foot. Three groups: Wallet, Liquid (Liquid assets, Loans, LiquiDEX, Peg —
  a loan is a Liquid covenant), System.
- **Phone**: a header (the wallet's plate and name, the sync state) and a tab bar on `chrome`
  with every destination visible and labelled, the `CurrentMark` round the
  current one's pill. No carousel. Send and Receive live on the Dashboard; Wallet
  info lives in Settings.

## Flows

- Send starts with Bitcoin or Liquid, then asks for recipients and amounts.
  Add recipient spans the column. The next step groups fees and coin
  selection, followed by Review. Going back keeps the draft on that network.
  Choosing another network clears the draft.
- One question per step, in one column that keeps its width and position
  from the first step to the last.
- The last step says what is about to happen in the user's terms — amounts,
  addresses, fee, total — and carries the flow's one primary. Nothing is
  signed before the password gate.
- When an action is unavailable, the reason is written next to it. An
  action that can never apply is not drawn at all: a payment that came in
  is not ours to replace, so its row offers "Speed up" (a child pays, CPFP)
  and no "Cancel", and its speed-up offers no RBF.
- **A fee bump is one payment, not two.** The chain holds a second
  transaction for it — a CPFP child, a replacement — and Activity folds
  that into the row of the payment it belongs to (`foldFeeBumps`): one row,
  pending or confirmed, marked with the double bolt and the method, and
  one detail window that spells the bump out — what was done, what it
  cost, the other txid.
- After a send, the receipt offers the transaction two ways: in an
  explorer, and in this wallet's own Activity, its detail open.

## The moments

- **The balance and its chart.** The figure in `balanceHero`, its unit and
  its other denomination quiet beside it, the change with its period. The
  chart is the largest thing on the Dashboard: one line in the accent, the
  soft area under it, a muted grid, `monoSmall` axis labels, a dot on "now".
  Under the figure, once, what changed since the last visit: "Since you last
  opened: +0.00500000 BTC, 2 payments" — the difference in the figure's own
  coin unit (a fiat difference would mostly be the price), and the payments
  the engine lists that it did not list then. Either part goes when it
  cannot be worked out exactly; the line goes when nothing changed, on a
  first visit and under the privacy eye. It follows the chain switch, like
  the figure.
  The chart can be read back: under the pointer — on a phone, a press and
  a sideways drag; with the chart focused, the arrow keys — a hairline and
  a dot stand on one of the chart's own samples, never between two, and
  the figure becomes the balance then, its date in the caption's place
  ("On 22 Nov 2026, 19:00"). Leaving the chart, lifting the finger or
  Escape gives the figure back to now. Liquid's own chart reads back the
  same way, into its own figure.
- **The split** (Dashboard, under the chart). One card for the two chains,
  never a card each. A ring (`ShareDonut`) splits what the wallet holds
  between Bitcoin and Liquid, each slice in its chain's hue, the whole in
  its middle; a token has no price, so it has no slice and is counted in
  one quiet line. Beside the ring runs one ledger: the two chains as rows
  (logo, coins, balance over its fiat value), Liquid's tokens and its Loans
  row stepped in under Liquid, then the latest activity of both. Ring and
  ledger share one selection (`ShareSelection`): the pointer on a slice, a
  legend row or a chain's row previews that chain — the middle of the ring
  names it with its share, everything of the other chain drains — and a
  tap pins it, which narrows the activity to it ("Latest on Liquid"). The
  balance figure, chart and chain switch follow that pin. Choosing a
  chain above the chart also pins it below. All clears the pin. A wallet with one chain has nothing to split: its ledger is the
  card. A phone shows the ring alone over its assets list and its activity
  list, which are its legend. What is alive in it is under "Motion".
  Liquid's own split is the same ring over its assets, and the page's
  asset list is its other half: a row and its part of the ring light
  together, both ways (the pointer or the focus on a row previews its
  part; a tap on the ring pins one and lights its row, on a phone too —
  a tap on a row still opens the asset). An asset with no price is a short
  dashed mark on a thin orbit outside the ring — dashed is unknown, as on
  a wallet without its key — every mark the same length and evenly
  spaced, so it claims no share; pointed at, the middle names it, its
  amount, and "No price". The quiet line under the legend carries the
  dashes as its key.
- **The notes** (UTXOs, desktop). Each coin is a banknote printed in its
  tier's hue: the paper is the card washed with it, the edge and the
  engraving — a fine inner frame and the Templar cross in guilloche: a
  soft silhouette under a nest of the cross's own outline, set in a braided
  ring like the seal on a note, its fine waves and scallops drawn from the
  coin's outpoint, so no two notes are alike and the same coin always looks
  the same — are the hue itself, and the tier is a word in it. The writing
  and the seal never share paper (`NoteFace`): the figures keep a column
  of their own on the left, wide enough for an eight-decimal amount set
  whole, and the seal stands at the note's right edge on what that column
  leaves — as large as that paper allows, so a longer note carries a
  larger seal, and nothing is printed over the amount or under it. The
  amount stays ink. Every note is one height (`kNoteHeight`) and its tier
  sets its length, five lengths for five denominations, so a row lines up
  and a coin worth more is a longer piece of paper. Paper is cut nearly
  square: radius 4. Frozen and pending are states, not colours: they drain the note to
  iron. A pending coin — a payment on its way in, the change of one on its
  way out, a consolidation waiting for its block — is that grey note with
  its loading drawn on it: a stroke running round its edge and a spinner
  beside "Pending", its three lines standing where a banknote's do. A note
  carries its label, the one the user wrote, and its two controls only
  under the pointer, the focus or a pick — a wall at rest is paper. The
  controls come over the end of the writing's lines, on a patch of the
  paper's own tone; never over the seal.
- **The address cards.** A coin sits on an address, and two coins on one
  address are tied together on-chain. So the wall keeps every note in the
  card of its address (`AddressTray`), the cards one under the other at
  the page's width (`AddressCards`, 12 px apart), the fullest first — never
  a grid of boxes. A card is the kit's card (panel, hairline, radius 12)
  and wears no colour of its own. Its head is one line: the address's
  swatch, its label as a tag, the address in mono (in ink when it has no
  label, quieter beside one), and on the far side how many coins it holds
  and what they add up to; a hairline; then the notes, wrapping, inset
  16. Label and colour are the ones Receive gives the address, and can be
  changed from the card; its two controls — label, copy — come with the
  pointer anywhere on the card, at the end of the head; the tag is its own
  editor. Wherever coins are picked — Send's coin picker, in its list and
  its notes alike — they sit in their address's card the same way.
- **The coin list.** The same coins as a ledger: each row leads with its
  note in miniature (`MiniNote`, the five lengths again), then the coin and
  its label, the address under *its* tag (or its colour's square), the tier
  with the share and its meter, the amount over its fiat value. A phone has
  no wall: it shows the same cards with the coins as rows
  (`AddressCoinGroup`), each head on two lines — the swatch, the label (or
  the address) over the address, the count and the sum — and the whole
  head opens the label prompt.
- **The counter** (the selection's bar, desktop and phone). What is picked
  is laid out at the foot as its notes in miniature (`MiniNote`), in the
  order it was picked — on a phone on a line of their own — then how many
  and what a spend of them would take (`SelectionFigure`). A frozen coin,
  or one a payjoin holds, can be picked but is never spent: its note is
  drained and the line says it was not counted. Past what the bar holds,
  the rest is a count (`+4`). The title's line keeps saying what is on
  screen; the selection is the counter's.
  When what a spend would take sits on two addresses or more, one line in
  the secondary ink under it says so with the count — "These coins sit on
  3 addresses; spending them together links them" (`LinkedAddressesLine`)
  — on the consolidation bar too. A fact, not an alarm: no colour, no
  icon, no banner; it folds open and shut with the selection.
- **The keys** (desktop). The coins answer the keyboard as the entry
  screen's wallets do: the arrows move a cursor — on the wall left and
  right coin by coin, up and down to the first coin of the address above
  or below; in the list up and down a row — Space picks, F freezes or
  unfreezes the coin under it (the selection when no coin has it), Enter
  opens its details, Esc lets the selection go (or leaves a consolidation
  being prepared). The cursor is the focus, so the coin under it wears the
  focus ring and its two controls; a click puts it there without the
  ring. A coin on its way is skipped. The keys are printed as keycaps at
  the page's foot, Esc only while there is something to let go; they act
  only while the focus is the page's or a coin's, never a field's. A
  frozen coin is refused by Space exactly where a click refuses it. A
  phone keeps its touch and prints no keys.
- **The flow** (Send review, and a fee bump's before and after):
  `TxFlowDiagram`. Inputs on the left, outputs and the fee on the right,
  joined by curves through one node. Each box is washed in its role's hue
  and its curve follows; the recipient is the accent. A fee bump is a
  **pair**: the transaction as it stands on the left, an arrow, and as it
  will be on the right — two compact diagrams drawn to one scale, so a box
  is as tall as what it holds is large, an output that shrank is a shorter
  box with the difference written on it, and one that is gone is a missing
  box. "Before" is drawn only where it can be worked out exactly from what
  the engine gave. The inspection of a transaction to co-sign tells the
  same story as a list, because there every outpoint and address is
  printed in full.
  A consolidation's review draws its flow too: many coins into one, the
  coins on the left, the new coin ("New coin", change's hue — it comes
  back) and the fee on the right, compact and to scale against what the
  coins hold together, both columns even on a phone. It is drawn from the
  engine's reading of the transaction it built (`ConsolidationFlow`), and
  not at all when that reading leaves an amount or the fee unknown. A
  frozen coin is never among its inputs.
- **Welcome** pairs the create and restore actions with startup preferences.
  The connection editor is optional. Its node and relay overrides take
  effect at the next launch. The Tor controls separate the current connection
  from the preference to connect before startup requests.
- **The ring and the register** (the entry screen). One card of two
  halves, alone on the page. The right half is the register: a row a
  wallet — a 40 px circle in the wallet's own colour round the glyph of
  its kind, its name over how its keys are held, its digit in a 32 px
  circle — with no rule between rows and, at its foot, New wallet and
  Restore as ghost buttons. The left half is the wallet under the cursor,
  and its **ring** (`WalletRing`) is how that wallet is held, drawn: one
  arc a key of its policy, the arcs a spend needs lit in the wallet's
  colour, the others in `edgeStrong`; a single key is a closed circle; a
  wallet that holds no key is a dashed track. The ring's centre says the
  same in words ("2 of 3 · Keys to spend", "1 key · On this device", "No
  key · Watches only"). A ring is never drawn from a number the engine did
  not give: a multisig whose threshold is unknown is a closed circle that
  says "Multisig". Under it: the name, its chains as their logos, its
  fingerprint, when it was last opened, and Open — the screen's one filled
  control, in the wallet's colour. The screen exists to get back into a
  wallet, almost always the same one, so the cursor starts on the wallet
  opened last and Enter opens it; the arrows and the pointer move the
  cursor, and 1–9 open a row outright. The rows keep the order of their
  kinds, so a digit means the same wallet every day; the keys are printed
  as keycaps at the foot. The card keeps one height: past six wallets the
  register scrolls inside it and a search field stands above. The foot's
  left corner is the network switch (Testnet / Regtest, the testnet dot);
  the top bar carries the built-in Tor connection control
  and the theme, then a hairline, then the storage lock. On a phone there
  is no second half: "Wallets" and the count, Restore and New wallet as
  two halves, then the rows of one card, each with the same circle, its
  chains, a multisig's threshold and its fingerprint; a tap opens the row.
- **The ring that counts signatures** (co-signing, the co-signatures sheet,
  the review of a transaction several keys sign). The same ring
  (`SignatureRing`), 88 px, before the state in words: one arc a key the
  engine named, lit in the wallet's colour once the engine says that key has
  signed, the count in its middle ("1 of 2" over "signed") and what the arcs
  are under the state ("3 keys · 2 signatures needed"). A key keeps its arc
  — the wallet's own key order, then any key it does not know by
  fingerprint — so the arc that lights is the row whose seal stamps. Where
  the engine named no keys there is no ring: a seal per required signature
  says it.
- **The keys** (Wallet info, its first card). The ring at 168 with the
  quorum in its middle, and beside it (under it on a phone) the key in view
  in one block of fixed height. A multisig is an arc a key the engine
  listed, the key on this device lit in the wallet's colour — *this is
  yours* — and said in words ("Key 1 is on this device"). An arc under the
  pointer, tapped, or reached with Tab and the arrows names its key: the
  name the wallet gave it, its fingerprint in mono, its path; a
  screen reader hears the same per arc. A single key is the closed circle
  and its fingerprint; a wallet that holds no key is the dashed track and
  the fingerprint it watches. A multisig whose keys the engine did not list
  is the closed circle that says "Multisig".

## The seal

`SealMark` is the Templar cross in a ring. Stamped (accent fill, cross in
`onAccent`) means *this key has signed*; empty (hairline ring, faint cross)
means *this signature is still missing*. It appears wherever signatures are
counted — a multisig's m-of-n, a PSBT being passed around, the moment a
transaction is signed — and nowhere else. It is not a logo, not a bullet,
not a success icon for anything that is not a signature. Where a block is
about a multisig and nothing has been signed, the mark is the key ring
(`KeyRingMark`), not the seal. The seal is stamped per signature; where
the wallet ring stands beside them, the ring counts them, and no row of
seals counts them again.

## Motion

- One curve, `AppMotion.settle`, and it does not overshoot. Durations:
  `instant` 120 (hover, press), `quick` 160 (toggles, selection), `standard`
  220 (menus, expansion), `emphasized` 360 (things that enter), `grand` 500
  (the chart's first draw).
- A hover is a surface change; a press is a 0.98 scale; a menu fades and
  rises a few pixels; a changed figure tweens.
- Nothing loops unless it is live (a sync in progress, a pending
  transaction, a payjoin link being made). Nothing bounces, floats or
  parallaxes.
- **A code being made** (the payjoin window) is its frame in the well's
  tone with a field of faint dots; a soft ring of them brightens and
  swells a little as it travels from the centre to the corners, once every
  2.4 s, each dot a touch early or late so the ring is never quite a
  circle. When the code is there it takes the frame's place in one motion
  (`grand`: the frame to white and the code with its mark in, over its
  first 360 ms; what goes with the code follows 140 ms behind).
- **The live edge** (`LiveEdge`) is how a thing in motion says so: an
  outline painted over its own border, never around it. Three states.
  *Breathing* — it waits on the network: the row of a pending transaction
  or operation in Activity, in `pending` orange, swelling and fading
  slowly; also "Use Payjoin" while its link is out. *Working* — the app
  is doing something to it now: a stroke runs round the dialog while a
  transaction is signed, answered or broadcast, or while a payjoin waits
  for the other side (the payer of a link, the receiver of a payment), and
  round the flow on Send's review while it is sent (in the accent, the
  colour chosen in Settings), round a coin that is on its way (in the
  secondary ink). *Done* — it landed: the outline draws itself closed, in
  `success`, once, and stays — the signed transaction's dialog, the "Sent"
  receipt, the payment received on a payjoin link. Green only once it
  landed.
- **The sync's mark** (`SyncMark`, the sidebar's foot and the phone's
  header) is the live edge at the size of a dot. While a sync runs a
  stroke runs round a faint circle in the accent's glyph, for as long as
  it lasts. When it went through, the stroke draws the circle shut in
  `success` (`LiveEdge.close`) and the circle draws in to the green dot
  that stands after it (`standard`). A partial or failed sync does not
  close: the circle fades and its own dot — warning, danger — stands with
  its word, as before.
- **A payment that confirms in front of the user** (Activity). When a sync
  brings the first confirmation of a row the list was showing as pending,
  its breathing edge closes in `success`, once, where the row stood
  (`LiveEdge.close`, then a beat); then the row fades and rises 8 px into
  its day group (`emphasized`) — opacity and a transform in its new place,
  never a slide down the list, and the list's layout simply settles. Only
  a row that was on screen as pending: opening the page, scrolling, a
  rebuild or a row already confirmed play nothing, and it never replays.
  The row stays tappable throughout.
- **How deep it sits.** A transaction one to five blocks deep carries a
  ring of six in its status dot's place (`ConfirmationArc`, 12 px): a
  whole track in `edgeStrong`, one sixth lit in ink per confirmation the
  engine counts, a hair between sixths. Ink, not a status colour:
  confirmed is the normal state. The words say the same — "3
  confirmations" on the row, "3 of 6 confirmations" in the detail, the
  tooltip and the semantic label. From six on the ring is gone; a row with
  no count of its own (an operation, a Liquid leg) draws none. A block
  that lands while it is on screen draws its sixth in (`standard`).
- **The privacy eye rolls.** Toggled, every `Amount` on screen rolls its
  characters to bullets — the figure slides up out of its line as the
  bullets come up from under it, one character after another from the
  left, clipped to the line — and back the other way (`emphasized`, the
  one curve). No blur, no fade to grey. The layout is the new string's
  from the first frame and the roll is paint over it, so no width is ever
  animated. At rest an amount is a plain line of text; nothing rolls on
  opening a page or on a rebuild.
- **The wallet ring** (`WalletRing`, the entry screen) moves three ways,
  each for a fact. *It changes shape* when the cursor moves to another
  wallet: its arcs settle from one policy to the next (`emphasized`) while
  the words under it fade out and the new ones in, and the cursor's
  raised surface glides to the row (`quick`, a transform). *A stroke runs
  round it* from the moment a wallet is opened — password given, device
  chosen — while the engine opens it. *It closes*, once, when the wallet
  is open (`WalletRing.close`, 420): the stroke draws the circle shut and
  only then is the page left. That is all the opening adds, and it never
  holds a key press: a second Enter is ignored, not queued. The wallets
  themselves come in once when the list is read, one after the other
  (fade, 8 px rise), and never again on that page.
- **A key stands out.** On Wallet info, the arc being looked at keeps its
  colour (an unlit one takes the secondary ink) while the others step back
  (`quick`), and the words beside the ring fade to that key's. The focused
  arc wears the neutral focus ring. Nothing moves the page.
- **A signature lights its arc.** On a ring that counts signatures, the arc
  of the key that signed fills with the wallet's colour from its start
  (`emphasized`), in the same frame its seal stamps. Nothing else moves, and
  signing never waits for it.
- **Entering a wallet** says which wallet the app now is, once. When the
  shell's page has come in, the wallet's plate draws the circle the entry
  screen just closed on it — one stroke from the top, in the wallet's
  colour (`WalletRing.close`) — and every mark of the accent settles from
  the one the app wore before into the wallet's colour (a colour tween,
  `emphasized`). Once per wallet entered: opening one from the entry
  screen, or the wallet changing inside the shell; never a page change or
  a sync. It holds no key and no tap.
- Animate colour, opacity and transform. Never width, height or position
  — except a panel folding open or shut (an expander, the payjoin stage
  once its code is gone), which settles to its new height.
- **The counter** moves two ways, each for a fact: a coin picked comes
  into it as its note (a fade and a slight scale, `quick`), and its sum
  counts from the old figure to the new one (`standard`), tabular, eight
  decimals all the way.
- Small rewards, each tied to something true: the chart draws itself and
  lands a dot on "now"; a copy turns into a green check; the seal stamps
  and the dialog's edge closes in green when a signature lands; amounts
  echo their other unit under the field while you type.
- A scrubbed chart follows the pointer with no tween — a reading must not
  lag — and only the hairline's coming and going fades (`quick`); the
  figure's block keeps its height, so nothing under the pointer moves.
- The Dashboard's figure counts from the balance it showed to the one a
  sync brought (`grand`, the one curve): a whole, tabular figure at every
  frame, in fiat or in coin, never abbreviated. Never on a plain rebuild,
  never under the privacy eye.
- The Dashboard's split keeps four such facts: a chain with a payment
  still unconfirmed breathes (its slice, one `LiveEdge.breath` per swell)
  and its row says how many are pending; a chain's part of what changed
  since the last visit (`+0.00100000 LBTC since your last visit`, for as
  long as the page stays up) — only when the hero's line does not already
  say it: both chains moved, or the whole cannot be stated; funds that
  land while the page is open count up to the new balance and draw their
  slice again, once; and a chain that holds nothing offers Receive instead
  of a row of zeros.
- All of it is skipped under `AppMotion.reduced` / `prefers-reduced-motion`.

## The phone

Same icons, same palette, same type — a wallet, not two wallets. What
changes is geometry.

- Buttons are 54 dp tall (44 when `dense`), radius 12, label 16 px.
- Fields are filled `panelInset`, radius 12, at least 56 dp, no border at
  rest, a 1.5 px `focus` ring. An `eyebrow` label sits above the field.
- Body text is 15–16 px. Nothing is under 11 px.
- Every touch target is at least 48 dp (`AppLayout.minTouchTarget`).
- Sheets instead of dialogs, one column, stacked cards.
- Every phone layout is behind `AppLayout.isPhone(context)`.

## Never

- A fifth surface tone, a gradient, a glow, a blur.
- Accent as decoration, or a second filled accent control on a screen.
- Accent text, or an accent ring around a control.
- A colour that is not data, or data shown by colour alone.
- An uppercase label, a bold weight, a `fontSize:` literal.
- A colour defined outside `AppColors` / `AppScheme`.
- A control under 48 dp on touch.
- A tab bar taller than a fifth of the screen.
- Copy that says "this computer" on a phone, or "verified" for something the
  app has not verified.
- A number the engine did not give us, presented as if it had.
