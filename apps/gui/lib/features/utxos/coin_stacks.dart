part of 'utxo_screen.dart';

String _nameOf(String? address) => address == null
    ? 'Unknown address'
    : AddressLabelStore.instance.labelFor(address) ?? shortCoinAddress(address);

class _AddressIcon extends StatelessWidget {
  const _AddressIcon(this.address, {this.size = AppSpacing.xl});
  final double size;
  final String? address;
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Icon(
      Icons.qr_code_2_outlined,
      size: size,
      color: address == null ? s.inkSecondary : addressHueOf(s, address!),
    );
  }
}

/// One group in the desktop column or the phone's address dialog.
class _StackTile extends StatelessWidget {
  const _StackTile({
    required this.group,
    required this.coins,
    required this.current,
    required this.onTap,
    this.onInfo,
  });
  final AddressGroup group;
  final List<Utxo> coins;
  final bool current;
  final VoidCallback onTap;
  final VoidCallback? onInfo;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final address = group.address;
    final label = address == null
        ? null
        : AddressLabelStore.instance.labelFor(address);
    final items = [for (final i in group.indices) coins[i]];
    final picked = items.where((u) => u.isSelected).length;
    final sum = coinSumText(items);
    final phone = AppLayout.isPhone(context);
    final info = onInfo;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Semantics(
        selected: current,
        child: Material(
          color: current ? s.selected : s.panel,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: current ? s.accent : s.edge),
            borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  _AddressIcon(address),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _nameOf(address),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (label == null
                                      ? AppTypography.mono
                                      : AppTypography.numeric)
                                  .copyWith(color: s.ink),
                        ),
                        if (label != null && address != null)
                          Text(
                            shortCoinAddress(address),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.monoSmall.copyWith(
                              color: s.inkSecondary,
                            ),
                          ),
                        const SizedBox(height: AppSpacing.xs),
                        if (sum != null)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Amount(
                              sum,
                              style: AppTypography.numeric.copyWith(
                                color: s.ink,
                              ),
                            ),
                          ),
                        Text(
                          picked > 0
                              ? '$picked of ${items.length} picked'
                              : coinCountText(items.length),
                          style: AppTypography.caption.copyWith(
                            color: s.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (phone && info != null)
                    IconButton(
                      tooltip: 'Address details',
                      onPressed: info,
                      icon: const Icon(Icons.info_outline),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A note in either layout, or a two-line ledger row on a phone.
class _StackCoin extends StatelessWidget {
  const _StackCoin({
    super.key,
    required this.coin,
    required this.note,
    required this.showAddress,
    required this.onTap,
    required this.onDetails,
    this.node,
  });
  final Utxo coin;
  final bool note;
  final bool showAddress;
  final VoidCallback onTap;
  final VoidCallback onDetails;
  final FocusNode? node;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final u = coin;
    final hue = u.isFrozen || u.reserved
        ? s.hueSlate
        : u.isPending
        ? s.hueGold
        : s.hueTeal;
    final name = u.label?.trim().isNotEmpty == true
        ? u.label!
        : u.shortOutpoint;
    final amount = Amount(
      u.displayAmount,
      style: (note ? AppTypography.balanceMedium : AppTypography.numeric)
          .copyWith(color: s.ink),
    );
    final status =
        u.isFrozen || u.reserved || u.isPending || u.state == UtxoState.dusty;
    final mark = UtxoStateMark(state: u.state, reserved: u.reserved);
    final title = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTypography.bodyOf(
        context,
      ).copyWith(color: note ? s.inkSecondary : s.ink),
    );
    final body = note
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: amount),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Icon(
                    Icons.payments_outlined,
                    color: hue,
                    size: AppSpacing.iconSmall,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: title),
                ],
              ),
              if (status) FittedBox(fit: BoxFit.scaleDown, child: mark),
            ],
          )
        : Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    title,
                    if (showAddress)
                      Row(
                        children: [
                          _AddressIcon(u.address, size: AppSpacing.iconSmall),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              _nameOf(u.address),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.caption.copyWith(
                                color: s.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    if (status) FittedBox(fit: BoxFit.scaleDown, child: mark),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(fit: BoxFit.scaleDown, child: amount),
                ),
              ),
            ],
          );
    return Material(
      color: note
          ? s.wash(hue)
          : u.isSelected
          ? s.selected
          : s.panel,
      shape: note
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
              side: BorderSide(color: u.isSelected ? s.ink : s.washEdge(hue)),
            )
          : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        focusNode: node,
        onTap: u.isPending ? onDetails : onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: note ? 112 : AppSpacing.huge),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (note)
                Positioned(
                  right: AppLayout.minTouchTarget,
                  child: IgnorePointer(
                    child: NoteWatermark(
                      outpoint: u.outpoint,
                      color: hue.withValues(alpha: 0.38),
                    ),
                  ),
                ),
              Row(
                children: [
                  if (u.isPending)
                    SizedBox.square(
                      dimension: AppLayout.minTouchTarget,
                      child: Icon(Icons.schedule_outlined, color: hue),
                    )
                  else
                    Semantics(
                      label: u.isSelected ? 'Deselect' : 'Select',
                      child: Checkbox(
                        value: u.isSelected,
                        onChanged: (_) => onTap(),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: AppSpacing.sm,
                        bottom: AppSpacing.sm,
                        right: note ? AppSpacing.huge : 0,
                      ),
                      child: body,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Coin details',
                    onPressed: onDetails,
                    icon: const Icon(Icons.more_horiz),
                  ),
                ],
              ),
            ],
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
    required this.remove,
  });
  final List<Utxo> coins;
  final bool liquid;
  final bool canSend;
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
              child: SelectionFigure(count: count),
            ),
            LinkedAddressesLine(addresses: count.addresses),
            for (final g in groupCoinsByAddress(_items)) ...[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  _AddressIcon(g.address),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _nameOf(g.address),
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
            foregroundColor: s.hueViolet,
            minimumSize: const Size(0, AppLayout.minTouchTarget),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Back'),
        ),
        if (!widget.liquid)
          SecondaryButton(
            label: 'Consolidate',
            onPressed: spendable >= 2
                ? () => finish(_SelectionAction.consolidate)
                : null,
          ),
        PrimaryButton(
          label: 'Continue to send',
          onPressed: widget.canSend && spendable > 0
              ? () => finish(_SelectionAction.send)
              : null,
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
            u.displayAmount,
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
