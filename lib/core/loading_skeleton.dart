import 'package:flutter/material.dart';

class SessionLoadingScreen extends StatelessWidget {
  const SessionLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: SizedBox(
                width: 380,
                child: LoadingSkeleton(
                  label: 'Restoring your session',
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SkeletonBlock(width: 64, height: 64, radius: 16),
                      SizedBox(height: 20),
                      SkeletonBlock(width: 190, height: 24),
                      SizedBox(height: 28),
                      SkeletonBlock(height: 52),
                      SizedBox(height: 12),
                      SkeletonBlock(height: 52),
                      SizedBox(height: 20),
                      SkeletonBlock(height: 46),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class LoadingSkeleton extends StatefulWidget {
  const LoadingSkeleton({
    super.key,
    required this.child,
    this.label = 'Loading',
  });

  final Widget child;
  final String label;

  @override
  State<LoadingSkeleton> createState() => _LoadingSkeletonState();
}

class _LoadingSkeletonState extends State<LoadingSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _shimmer.stop();
    } else if (!_shimmer.isAnimating) {
      _shimmer.repeat();
    }
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      label: widget.label,
      child: ExcludeSemantics(
        child: _shimmer.isAnimating
            ? AnimatedBuilder(
                animation: _shimmer,
                child: widget.child,
                builder: (context, child) {
                  final position = -2.5 + 5 * _shimmer.value;
                  return ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) => LinearGradient(
                      begin: Alignment(position - 0.8, -0.2),
                      end: Alignment(position + 0.8, 0.2),
                      colors: [
                        scheme.surfaceContainerHighest,
                        scheme.outlineVariant,
                        scheme.surfaceContainerHighest,
                      ],
                    ).createShader(bounds),
                    child: child,
                  );
                },
              )
            : widget.child,
      ),
    );
  }
}

class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({
    super.key,
    required this.height,
    this.width = double.infinity,
    this.radius = 8,
  });

  final double height, width, radius;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}

/// A fixed set of placeholders that also fits inside scrollable dialogs.
class SkeletonRows extends StatelessWidget {
  const SkeletonRows({
    super.key,
    this.count = 3,
    this.rowHeight = 62,
    this.label = 'Loading',
  });

  final int count;
  final double rowHeight;
  final String label;

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
        label: label,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < count; index++) ...[
              if (index > 0) const SizedBox(height: 10),
              SkeletonBlock(height: rowHeight, radius: 12),
            ],
          ],
        ),
      );
}

class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key, required this.showFinances});

  final bool showFinances;

  @override
  Widget build(BuildContext context) => ListView(
        children: [
          LoadingSkeleton(
            label: 'Loading dashboard',
            child: LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth > 1200 ? 4 : 2;
              final gap = constraints.maxWidth < 600 ? 12.0 : 16.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Column(
                children: [
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (var index = 0;
                          index < (showFinances ? 10 : 5);
                          index++)
                        SkeletonBlock(width: width, height: 112, radius: 16),
                    ],
                  ),
                  if (showFinances) ...[
                    const SizedBox(height: 16),
                    const SkeletonBlock(height: 200, radius: 16),
                  ],
                ],
              );
            }),
          ),
        ],
      );
}
