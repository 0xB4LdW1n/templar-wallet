part of 'utxo_screen.dart';

String _nameOf(String? address, [int? index]) => address == null
    ? 'Unknown address'
    : AddressLabelStore.instance.labelFor(address) ??
          (index == null ? shortCoinAddress(address) : 'Address ${index + 1}');

class _AddressStyle {
  const _AddressStyle(this.name, this.sw);
  final String name;
  final _Swatch sw;
}

BoxDecoration _panel(
  AppScheme s,
  _Swatch sw, {
  bool active = true,
  bool summary = false,
}) {
  final base = s.isDark
      ? Color(
          summary
              ? 0xff181a20
              : active
              ? 0xff1b1c22
              : 0xff1a1b20,
        )
      : s.panel;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(summary ? 14 : 13),
    border: Border.all(
      color: summary
          ? sw.edge
          : active
          ? sw.accent
          : s.isDark
          ? const Color(0xff34363f)
          : s.edge,
    ),
    color: base,
    gradient: active
        ? LinearGradient(
            begin: const Alignment(-1, -.4),
            end: const Alignment(1, .4),
            colors: [Color.alphaBlend(sw.wash, base), base],
            stops: const [0, .82],
          )
        : null,
  );
}

class _StackTile extends StatelessWidget {
  const _StackTile({
    required this.style,
    required this.amount,
    required this.address,
    required this.count,
    required this.selected,
    required this.current,
    required this.onTap,
    this.onInfo,
    required this.large,
  });
  final _AddressStyle style;
  final String? amount, address;
  final int count, selected;
  final bool current, large;
  final VoidCallback onTap;
  final VoidCallback? onInfo;
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final sw = style.sw;
    Widget sheet(double inset, double offset, Color color, Color edge) =>
        Positioned(
          top: offset + 6,
          left: inset,
          right: inset,
          bottom: -offset,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: current
                  ? sw.back
                  : s.isDark
                  ? color
                  : s.panelInset,
              border: Border.all(
                color: current
                    ? sw.edge
                    : s.isDark
                    ? edge
                    : s.edge,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxWidth < 270;
        final muted = selected > 0 ? sw.accent : _sub(s);
        return Padding(
          padding: EdgeInsets.only(bottom: large ? 28 : 23),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (count > 1) ...[
                sheet(13, 10, const Color(0xff1d1f24), const Color(0xff32343c)),
                sheet(6, 5, const Color(0xff24262c), const Color(0xff41434e)),
              ],
              Material(
                color: Colors.transparent,
                child: Ink(
                  decoration: _panel(s, sw, active: current),
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(13),
                    child: Padding(
                      padding: EdgeInsets.all(
                        compact
                            ? 13
                            : large
                            ? 20
                            : 16,
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              _mark(
                                sw,
                                filled: current,
                                size: compact ? 35 : 42,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _line(
                                      style.name,
                                      _type(16, _ink(s), weight: 600),
                                    ),
                                    if (address != null)
                                      _fit(
                                        Text(
                                          shortCoinAddress(address!),
                                          style: _type(
                                            13,
                                            s.isDark
                                                ? const Color(0xffb1b5c3)
                                                : _sub(s),
                                            mono: true,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (onInfo != null)
                                IconButton(
                                  tooltip: 'Address details',
                                  onPressed: onInfo,
                                  icon: _glyph('info', 20, sw.accent),
                                )
                              else if (current)
                                _glyph('tick', 19, sw.accent),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: _fit(
                                  amount == null
                                      ? Text(
                                          'Multiple assets',
                                          style: _type(14, _sub(s)),
                                        )
                                      : _Money(amount!, 17),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _glyph('note', 16, muted),
                              const SizedBox(width: 5),
                              Text(
                                '${selected > 0 ? "$selected / " : ""}$count UTXO',
                                style: _type(
                                  compact ? 12 : 13,
                                  muted,
                                  weight: 500,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AddressHeader extends StatelessWidget {
  const _AddressHeader({
    required this.style,
    required this.address,
    required this.amount,
    required this.description,
    required this.edit,
    required this.large,
  });
  final _AddressStyle style;
  final String? address, amount;
  final String description;
  final VoidCallback edit;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final sw = style.sw;
    final a = address;
    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxWidth < 500;
        final emphasis = TextStyle(
          color: sw.accent,
          fontWeight: FontWeight.w600,
        );
        return Container(
          decoration: _panel(s, sw, summary: true),
          padding: compact
              ? const EdgeInsets.all(13)
              : EdgeInsets.symmetric(
                  vertical: large ? 22 : 19,
                  horizontal: large ? 25 : 21,
                ),
          child: Column(
            children: [
              Row(
                children: [
                  _mark(sw, size: compact ? 37 : 48),
                  SizedBox(width: compact ? 7 : 13),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ADDRESS',
                          style: _type(
                            12,
                            sw.accent,
                            weight: 600,
                            tracking: 1.15,
                          ),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: _line(
                                style.name,
                                _type(
                                  compact ? 17 : 20,
                                  _ink(s),
                                  weight: 600,
                                  tracking: -.4,
                                ),
                              ),
                            ),
                            if (a != null)
                              IconButton(
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                tooltip: 'Label address',
                                onPressed: edit,
                                icon: _glyph('edit', 18, _sub(s)),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 34,
                                  height: 30,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (amount != null)
                          _fit(_Money(amount!, compact ? 16 : 22, unit: 14)),
                        _fit(Text(description, style: _type(13, _sub(s)))),
                      ],
                    ),
                  ),
                ],
              ),
              if (a != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.only(left: 13, right: 7),
                  decoration: BoxDecoration(
                    color: s.isDark ? const Color(0x66090a0d) : s.panelInset,
                    border: Border.all(
                      color: s.isDark ? const Color(0x0dffffff) : s.edge,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: SelectableText.rich(
                          TextSpan(
                            style: _type(
                              c.maxWidth < 575 ? 13 : 16,
                              s.isDark
                                  ? const Color(0xffc4c8d3)
                                  : s.inkSecondary,
                              mono: true,
                            ),
                            children: a.length < 16
                                ? [TextSpan(text: a, style: emphasis)]
                                : [
                                    TextSpan(
                                      text: a.substring(0, 8),
                                      style: emphasis,
                                    ),
                                    TextSpan(
                                      text: a.substring(8, a.length - 6),
                                    ),
                                    TextSpan(
                                      text: a.substring(a.length - 6),
                                      style: emphasis,
                                    ),
                                  ],
                          ),
                        ),
                      ),
                      IconButton(
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(38, 38),
                        ),
                        tooltip: 'Copy address',
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: a));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Address copied'),
                                duration: Duration(seconds: 1),
                              ),
                            );
                          }
                        },
                        icon: _glyph('copy', 18, _sub(s)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

Widget _more(AppScheme s, VoidCallback onDetails, {bool note = false}) =>
    IconButton(
      onPressed: onDetails,
      tooltip: 'Coin details',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      icon: Container(
        width: 30,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: note ? const Color(0x4d111418) : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: _glyph('more', 20, note ? _ink(s) : _sub(s)),
      ),
    );

class _StackCoin extends StatelessWidget {
  final bool merging;
  final VoidCallback edit;
  const _StackCoin({
    required this.merging,
    required this.edit,
    super.key,
    required this.coin,
    required this.amount,
    required this.viewport,
    required this.phone,
    required this.node,
    required this.onTap,
    required this.onDetails,
  });
  final Utxo coin;
  final String amount;
  final double viewport;
  final bool phone;
  final FocusNode? node;
  final VoidCallback? onTap;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final u = coin;
    final locked = u.isFrozen || u.reserved;
    final (paper, deep, rim, tone) = !s.isDark
        ? (
            s.panel,
            s.panelInset,
            s.edge,
            locked
                ? s.inkSecondary
                : u.isPending
                ? s.hueGold
                : s.hueTeal,
          )
        : locked
        ? (
            const Color(0xff24272f),
            const Color(0xff2e323a),
            const Color(0xff535865),
            const Color(0xffbec5d8),
          )
        : u.isPending
        ? (
            Color(phone ? 0xff352a20 : 0xff342a20),
            Color(phone ? 0xff49351e : 0xff41321f),
            Color(phone ? 0xff795c37 : 0xff7a5d37),
            Color(phone ? 0xfff3c383 : 0xfff6c680),
          )
        : (
            Color(phone ? 0xff192c2c : 0xff192b2b),
            Color(phone ? 0xff213d36 : 0xff203a35),
            Color(phone ? 0xff37675d : 0xff376357),
            Color(phone ? 0xff91e2c8 : 0xff88dfc5),
          );
    final radius = BorderRadius.circular(phone ? 14 : 12);
    final btc = amount.endsWith('BTC');
    final title = Row(
      children: [
        _glyph('note', 19, tone),
        const SizedBox(width: 7),
        Flexible(
          child: _line(
            u.label ??
                (merging
                    ? 'Consolidating'
                    : phone
                    ? u.shortOutpoint
                    : 'Unlabelled'),
            _type(14, tone, weight: 600),
          ),
        ),
        if (!u.isPending && !phone) ...[
          const SizedBox(width: 10),
          _labelControl(u, edit, tone, compact: viewport < 1020),
        ],
      ],
    );
    final value = _fit(
      _Money(
        amount,
        phone
            ? btc
                  ? 21
                  : 26
            : (viewport * .021).clamp(22.0, 30.0),
        unit: 16,
        tone: tone,
      ),
    );
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          border: Border.all(
            width: u.isSelected ? 2 : 1,
            strokeAlign: u.isSelected ? 0 : -1,
            color: u.isSelected ? _ink(s) : rim,
          ),
          borderRadius: radius,
          gradient: LinearGradient(
            colors: [paper, deep],
            begin: const Alignment(-1, -.25),
            end: const Alignment(.8, .25),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          focusNode: node,
          focusColor: tone.withValues(alpha: .17),
          hoverColor: tone.withValues(alpha: .07),
          child: Stack(
            children: [
              if (!phone)
                Positioned.fill(
                  left: 5,
                  right: 5,
                  bottom: 5,
                  top: 5,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: rim.withValues(alpha: .5)),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: phone
                        ? btc
                              ? 0.50
                              : 0.59
                        : .465,
                    heightFactor: 1,
                    child: Row(
                      children: [
                        Expanded(
                          flex: phone ? 58 : 86,
                          child: Opacity(
                            opacity: phone
                                ? btc
                                      ? 0.33
                                      : 0.59
                                : viewport <= 800
                                ? 0.42
                                : .63,
                            child: NoteWatermark(color: tone),
                          ),
                        ),
                        Spacer(flex: phone ? 1 : 7),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                constraints: BoxConstraints(
                  minHeight: phone
                      ? 111
                      : viewport >= 1450
                      ? 145
                      : 128,
                ),
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.symmetric(
                  horizontal: phone ? 14 : 20,
                  vertical: 15,
                ),
                child: Row(
                  children: [
                    if (u.isPending)
                      _glyph('time', 20, tone)
                    else
                      Semantics(
                        container: true,
                        button: true,
                        onTap: onTap,
                        label: u.isSelected ? 'Deselect' : 'Select',
                        child: _Check(u.isSelected, phone: phone),
                      ),
                    SizedBox(width: 14),
                    Expanded(
                      child: FractionallySizedBox(
                        widthFactor: phone ? 0.72 : .69,
                        alignment: Alignment.centerLeft,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!phone) ...[
                              title,
                              SizedBox(height: u.isPending ? 7 : 2),
                            ],
                            value,
                            const SizedBox(height: 7),
                            if (phone) title,
                            if (locked)
                              UtxoStateMark(
                                state: u.state,
                                reserved: u.reserved,
                              )
                            else if (!phone || u.isPending)
                              _line(
                                [
                                  if (!phone) u.shortOutpoint,
                                  u.isPending
                                      ? 'Pending'
                                      : '${u.confirmations} conf.',
                                ].join(' · '),
                                _type(
                                  12,
                                  u.isPending
                                      ? tone
                                      : s.isDark
                                      ? const Color(0xffc1cacd)
                                      : _sub(s),
                                  mono: true,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!u.isPending && phone)
                Positioned(
                  right: 4,
                  bottom: 2,
                  child: _labelControl(u, edit, tone, compact: true),
                ),
              Positioned(
                top: 2,
                right: 3,
                child: _more(s, onDetails, note: true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Header and rows share a single set of breakpoints and column proportions.
Widget _columns({
  required Widget check,
  required Widget label,
  required Widget origin,
  required Widget confirmations,
  required Widget amount,
  Widget? more,
}) {
  return LayoutBuilder(
    builder: (_, c) {
      final wide = c.maxWidth >= 650;
      final middle = c.maxWidth >= 490;
      return Padding(
        padding: EdgeInsets.only(left: wide ? 15 : 9, right: wide ? 9 : 0),
        child: Row(
          children: [
            SizedBox(
              width: wide ? 40 : 32,
              child: Align(alignment: Alignment.centerLeft, child: check),
            ),
            Expanded(flex: 13, child: label),
            if (middle) ...[
              const SizedBox(width: 10),
              Expanded(flex: 11, child: origin),
            ],
            if (wide) SizedBox(width: 92, child: confirmations),
            const SizedBox(width: 6),
            Expanded(
              flex: middle ? 10 : 12,
              child: Align(alignment: Alignment.centerRight, child: amount),
            ),
            more ?? const SizedBox(width: 44),
          ],
        ),
      );
    },
  );
}

/// A row on the UTXO page. The manual picker in Send keeps its own layout.
class StackLedgerRow extends StatelessWidget {
  final bool merging;
  const StackLedgerRow._({
    required this.merging,
    super.key,
    required this.utxo,
    required this.amount,
    required this._style,
    required this.focusNode,
    required this.phone,
    required this.onTap,
    required this.onDetails,
    required this.edit,
    required this.editAddress,
  });
  final Utxo utxo;
  final String amount;
  final _AddressStyle _style;
  final bool phone;
  final FocusNode? focusNode;
  final VoidCallback? onTap, editAddress;
  final VoidCallback onDetails, edit;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final u = utxo;
    final sw = _style.sw;
    final locked = u.isFrozen || u.reserved;
    final tone = locked
        ? _sub(s)
        : u.isPending
        ? s.isDark
              ? const Color(0xfff6c680)
              : s.warning
        : s.isDark
        ? const Color(0xff88dfc5)
        : s.hueTeal;
    final check = u.isPending
        ? _glyph('time', 19, tone)
        : Semantics(
            container: true,
            button: true,
            onTap: onTap,
            label: u.isSelected ? 'Deselect' : 'Select',
            child: _Check(u.isSelected, phone: phone),
          );
    final money = _fit(
      _Money(
        amount,
        16,
        unit: phone ? 12 : 13,
        tone: u.isPending ? tone : null,
      ),
      alignment: Alignment.centerRight,
    );
    final more = _more(s, onDetails);
    final address = Row(
      children: [
        _glyph('address', phone ? 14 : 18, sw.accent),
        SizedBox(width: phone ? 5 : 9),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _line(
                _style.name,
                _type(phone ? 13 : 14, sw.accent, weight: 500),
              ),
              if (!phone && u.shortAddress != null)
                _line(u.shortAddress!, _type(12, _sub(s), mono: true)),
            ],
          ),
        ),
      ],
    );
    final state = u.isPending
        ? _fit(
            Text(
              merging ? 'Consolidating' : 'Pending',
              style: _type(12, tone, weight: 600),
            ),
          )
        : _fit(UtxoStateMark(state: u.state, reserved: u.reserved));
    final label = Row(
      children: [
        if (!u.isPending)
          _labelControl(u, edit, tone, compact: true)
        else
          Icon(
            merging ? Icons.merge_rounded : Icons.schedule_rounded,
            size: 19,
            color: tone,
          ),
        const SizedBox(width: 7),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _line(
                u.label ?? (merging ? 'Consolidating' : 'Unlabelled'),
                _type(14, _ink(s), weight: 500),
              ),
              _line(u.shortOutpoint, _type(12, _sub(s), mono: true)),
              if (locked ||
                  (u.isPending && (!merging || u.label != null)) ||
                  u.state == UtxoState.dusty)
                state,
            ],
          ),
        ),
      ],
    );
    return Ink(
      decoration: BoxDecoration(
        color: u.isSelected ? sw.wash : null,
        border: Border(
          left: BorderSide(
            width: 3,
            color: u.isSelected ? sw.accent : Colors.transparent,
          ),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        focusColor: sw.wash,
        child: Container(
          alignment: Alignment.centerLeft,
          constraints: BoxConstraints(minHeight: phone ? 64 : 74),
          padding: EdgeInsets.symmetric(vertical: phone ? 7 : 10),
          child: phone
              ? Row(
                  children: [
                    const SizedBox(width: 3),
                    check,
                    const SizedBox(width: 11),
                    Expanded(
                      flex: 6,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _line(
                            u.label ?? u.shortOutpoint,
                            _type(15, _ink(s), weight: 600),
                          ),
                          const SizedBox(height: 2),
                          address,
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      flex: 5,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [money, if (locked || u.isPending) state],
                      ),
                    ),
                    if (!u.isPending)
                      _labelControl(u, edit, tone, compact: true),
                    more,
                  ],
                )
              : LayoutBuilder(
                  builder: (_, c) => _columns(
                    check: check,
                    label: c.maxWidth >= 490
                        ? label
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [label, address],
                          ),
                    origin: InkWell(onTap: editAddress, child: address),
                    confirmations: Row(
                      children: [
                        _glyph(u.isPending ? 'time' : 'tick', 16, tone),
                        const SizedBox(width: 5),
                        Flexible(
                          child: _line('${u.confirmations}', _type(13, tone)),
                        ),
                      ],
                    ),
                    amount: money,
                    more: more,
                  ),
                ),
        ),
      ),
    );
  }
}

enum _SelectionAction { send, consolidate, label, freeze }

/// The same adaptive overlay as an Activity entry. Work only with the
/// displayed snapshot here. The owner checks it again on return.
class _SelectionReview extends StatefulWidget {
  const _SelectionReview({
    required this.coins,
    required this.liquid,
    required this.canSend,
    required this.styles,
    required this.btc,
    required this.remove,
  });
  final List<Utxo> coins;
  final bool liquid;
  final bool canSend, btc;
  final Map<String?, _AddressStyle> styles;
  final ValueChanged<String> remove;
  @override
  State<_SelectionReview> createState() => _SelectionReviewState();
}

class _SelectionReviewState extends State<_SelectionReview> {
  late final _items = widget.coins.toList();
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final count = SelectionCount(_items);
    final spendable = count.spendable.length;
    final frozen = _items.every((u) => u.isFrozen);
    void finish(_SelectionAction action) => Navigator.of(context).pop(action);
    return AppDialog(
      title: const Text('Selection summary'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: SelectionFigure(
                count: count,
                formatSats: widget.btc ? null : _sats,
              ),
            ),
            LinkedAddressesLine(addresses: count.addresses),
            for (final g in groupCoinsByAddress(_items)) ...[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  _mark(widget.styles[g.address]!.sw, size: 32),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.styles[g.address]!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.numeric.copyWith(color: s.ink),
                        ),
                        if (g.address != null &&
                            AddressLabelStore.instance.labelFor(g.address!) !=
                                null)
                          Text(
                            shortCoinAddress(g.address!),
                            style: AppTypography.monoSmall.copyWith(
                              color: s.inkSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              for (final i in g.indices) _buildRow(_items[i]),
            ],
            Wrap(
              children: [
                GhostButton(
                  icon: Icons.sell_outlined,
                  label: 'Label',
                  onPressed: () => finish(_SelectionAction.label),
                ),
                GhostButton(
                  label: frozen ? 'Unfreeze' : 'Freeze',
                  onPressed: () => finish(_SelectionAction.freeze),
                ),
              ],
            ),
            if (!widget.liquid && spendable < 2)
              const Text('Select at least two spendable coins to consolidate'),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: s.isDark ? const Color(0xffc8baff) : s.hueViolet,
            backgroundColor: s.isDark ? const Color(0xff2e2942) : s.panelInset,
            side: BorderSide(
              color: s.isDark ? const Color(0xff574c79) : s.hueViolet,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            minimumSize: const Size(0, AppLayout.minTouchTarget),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Back'),
        ),
        if (!widget.liquid)
          FilledButton(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
              minimumSize: const Size(0, 44),
              backgroundColor: const Color(0xff1a302f),
              foregroundColor: const Color(0xffa1e5d6),
              side: const BorderSide(color: Color(0xff376357)),
            ),
            onPressed: spendable >= 2
                ? () => finish(_SelectionAction.consolidate)
                : null,
            child: const Text('Consolidate'),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            minimumSize: const Size(0, 44),
            backgroundColor: s.isDark ? const Color(0xfff4f4f7) : s.ink,
            foregroundColor: s.isDark ? const Color(0xff16171a) : Colors.white,
          ),
          onPressed: widget.canSend && spendable > 0
              ? () => finish(_SelectionAction.send)
              : null,
          child: const Text('Continue to send'),
        ),
      ],
    );
  }

  Widget _buildRow(Utxo u) => Row(
    children: [
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              u.label ?? u.shortOutpoint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (u.label != null)
              Text(u.shortOutpoint, style: AppTypography.monoSmall),
            if (u.reserved || u.isFrozen)
              UtxoStateMark(state: u.state, reserved: u.reserved),
          ],
        ),
      ),
      Expanded(
        child: FittedBox(
          alignment: Alignment.centerRight,
          fit: BoxFit.scaleDown,
          child: Amount(
            widget.btc || !u.isBtcLike ? u.displayAmount : _sats(u.amount),
            style: AppTypography.numeric.copyWith(
              color: AppScheme.of(context).ink,
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Remove coin',
        onPressed: () {
          widget.remove(u.outpoint);
          setState(() => _items.remove(u));
          if (_items.isEmpty) Navigator.of(context).pop();
        },
        icon: const Icon(Icons.close),
      ),
    ],
  );
}
