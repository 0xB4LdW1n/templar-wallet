import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../services/price_service.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/cards.dart';
import '../../shared/widgets/segmented_switch.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

const _minRate = 0.1;
const _maxRate = 500.0;

double? parseFeeRate(String text) {
  final raw = text.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d*(?:\.\d?)?$').hasMatch(raw)) return null;
  final rate = double.tryParse(raw);
  return rate != null && rate >= _minRate && rate <= _maxRate ? rate : null;
}

enum FeeSpeed { slow, normal, fast }

class FeeRates {
  const FeeRates(this.slow, this.normal, this.fast);
  static const defaults = FeeRates(1, 3, 8);

  final double slow;
  final double normal;
  final double fast;

  double rate(FeeSpeed speed) => switch (speed) {
    FeeSpeed.slow => slow,
    FeeSpeed.normal => normal,
    FeeSpeed.fast => fast,
  };

  // Nearest preset on the same logarithmic scale as the slider.
  FeeSpeed closest(double rate) {
    if (rate < math.sqrt(slow * normal)) return FeeSpeed.slow;
    if (rate > math.sqrt(normal * fast)) return FeeSpeed.fast;
    return FeeSpeed.normal;
  }

  /// Only the public network name goes out. No wallet or payment data.
  static Future<FeeRates> fetch(String network) async {
    if (network != 'testnet4' && network != 'testnet') {
      throw ArgumentError.value(network);
    }
    final uri = Uri.https('mempool.space', '/$network/api/v1/fees/precise');
    final response = await http.get(uri).timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) throw const FormatException();
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    double read(String field) {
      final value = data[field];
      if (value is! num ||
          !value.isFinite ||
          value < _minRate ||
          value > _maxRate) {
        throw const FormatException();
      }
      return (value * 10).ceil() / 10;
    }

    final rates = FeeRates(
      read('hourFee'),
      read('halfHourFee'),
      read('fastestFee'),
    );
    if (rates.slow > rates.normal || rates.normal > rates.fast) {
      throw const FormatException();
    }
    return rates;
  }
}

/// One editable rate. Checking the mempool only updates the shortcuts;
/// the rate used for Review changes exclusively through a user action.
class FeeSelector extends StatefulWidget {
  const FeeSelector({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.estimatedVsize,
    required this.network,
    required this.rates,
    required this.onRates,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final int estimatedVsize;
  final String? network;
  final FeeRates rates;
  final ValueChanged<FeeRates> onRates;

  @override
  State<FeeSelector> createState() => _FeeSelectorState();
}

class _FeeSelectorState extends State<FeeSelector> {
  bool _checking = false;
  bool _failed = false;
  FeeSpeed? _picked;

  Future<void> _check() async {
    final network = widget.network;
    if (network == null || _checking) return;
    setState(() {
      _checking = true;
      _failed = false;
    });
    try {
      final rates = await FeeRates.fetch(network);
      if (mounted && widget.network == network) {
        _picked = null;
        widget.onRates(rates);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String _format(double rate) => rate.toStringAsFixed(rate % 1 == 0 ? 0 : 1);

  void _select(double rate, {FeeSpeed? speed}) {
    _picked = speed;
    final text = _format(rate);
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final rates = widget.rates;
    final rate = parseFeeRate(widget.controller.text);
    final speed = rate == null ? null : _picked ?? rates.closest(rate);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final scale = math.log(_maxRate / _minRate);
    final position = math.log((rate ?? _minRate) / _minRate) / scale;
    final fee = rate == null
        ? null
        : ((rate * 10).round() * widget.estimatedVsize + 9) ~/ 10;
    final fromMempool = rates != FeeRates.defaults;

    return FormCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedSwitch<FeeSpeed?>(
            expand: true,
            selected: speed,
            onChanged: (v) {
              if (v != null) _select(rates.rate(v), speed: v);
            },
            options: const [
              SegOption(value: FeeSpeed.slow, label: 'Slow'),
              SegOption(value: FeeSpeed.normal, label: 'Normal'),
              SegOption(value: FeeSpeed.fast, label: 'Fast'),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (final preset in FeeSpeed.values)
                Expanded(
                  child: Text(
                    '${_format(rates.rate(preset))} sat/vB',
                    textAlign: TextAlign.center,
                    style: caption,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: SizedBox(
              width: 216,
              child: TextField(
                key: const ValueKey('send-fee-rate'),
                controller: widget.controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textAlign: TextAlign.center,
                selectAllOnFocus: true,
                style: AppTypography.balanceLarge.copyWith(color: s.ink),
                decoration: InputDecoration(
                  suffixText: 'sat/vB',
                  suffixStyle: AppTypography.sectionTitle.copyWith(
                    color: s.inkSecondary,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                ),
                onChanged: (_) {
                  _picked = null;
                  widget.onChanged();
                },
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Slider(
            activeColor: s.accent,
            inactiveColor: s.edgeStrong,
            value: position.clamp(0, 1),
            semanticFormatterCallback: (v) =>
                '${_format(_minRate * math.exp(v * scale))} sat/vB',
            onChanged: (v) =>
                _select((_minRate * math.exp(v * scale) * 10).round() / 10),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0.1', style: caption),
              Text('500', style: caption),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (fee == null)
            Text(
              'Enter 0.1 to 500 sat/vB with at most one decimal place.',
              textAlign: TextAlign.center,
              style: AppTypography.body.copyWith(color: s.danger),
            )
          else ...[
            Text(
              '≈ ${PriceService.formatUnit(fee, sat: true)}',
              textAlign: TextAlign.center,
              style: AppTypography.balanceMedium.copyWith(color: s.ink),
            ),
            Text(
              'Estimated for ${widget.estimatedVsize} vB · Exact fee at review',
              textAlign: TextAlign.center,
              style: caption,
            ),
          ],
          if (widget.network != null) ...[
            Divider(height: AppSpacing.xxl, color: s.edge),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: AppSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _failed
                      ? 'Mempool unavailable. Rates unchanged.'
                      : fromMempool
                      ? 'Presets from mempool.space · ${widget.network}'
                      : 'Default rates · ${widget.network}',
                  style: caption,
                ),
                SecondaryButton(
                  icon: Icons.refresh,
                  label: _checking ? 'Checking…' : 'Check mempool.space',
                  isFullWidth: phone,
                  onPressed: _checking ? null : _check,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
