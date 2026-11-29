import 'dart:math';

import 'package:flutter/material.dart';

import '../../payments/domain/money.dart';
import '../../payments/domain/collection_totals.dart';

class CollectionChart extends StatelessWidget {
  const CollectionChart({
    super.key,
    required this.collections,
    required this.currency,
    required this.today,
  });
  final CollectionTotals collections;
  final String currency;
  final DateTime today;
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    final months = [
      for (var i = 5; i >= 0; i--) DateTime.utc(today.year, today.month - i),
    ];
    final totals =
        months.map((month) => collections.forMonth(currency, month)).toList();
    final maximum = max(1, totals.map((total) => total.abs()).reduce(max));
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 16 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Monthly collections',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
                '$currency · Payments less reversals on their recorded dates. '
                'Negative months are shown in red.',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 24),
            SizedBox(
              height: compact ? 145 : 180,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < months.length; i++)
                    Expanded(
                      child: Tooltip(
                        message: Money.format(totals[i], currency),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(
                                    begin: 0, end: totals[i].abs() / maximum),
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : const Duration(milliseconds: 550),
                                curve: Curves.easeOutCubic,
                                builder: (context, value, child) =>
                                    FractionallySizedBox(
                                        heightFactor: value, child: child),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  constraints: const BoxConstraints(
                                    minHeight: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: totals[i] < 0
                                        ? Theme.of(context).colorScheme.error
                                        : i == 5
                                            ? Theme.of(context)
                                                .colorScheme
                                                .primary
                                            : Theme.of(context)
                                                .colorScheme
                                                .secondaryContainer,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(6),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              names[months[i].month - 1],
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
