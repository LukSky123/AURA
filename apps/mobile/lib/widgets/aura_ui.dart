import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain.dart';
import '../theme/aura_theme.dart';

/// The state AURA's orb shows.
enum OrbMood { listening, paused, danger, done }

/// AURA's animated "assistant" orb: breathes softly while listening, sits
/// still when paused, pulses fast and red on danger.
class AuraOrb extends StatefulWidget {
  const AuraOrb({
    super.key,
    required this.mood,
    this.size = 220,
    this.child,
    this.onTap,
    this.semanticLabel,
  });

  final OrbMood mood;
  final double size;
  final Widget? child;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  State<AuraOrb> createState() => _AuraOrbState();
}

class _AuraOrbState extends State<AuraOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  Duration get _period => switch (widget.mood) {
        OrbMood.danger => const Duration(milliseconds: 900),
        OrbMood.listening => const Duration(milliseconds: 3200),
        _ => const Duration(milliseconds: 4000),
      };

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: _period);
    _sync();
  }

  @override
  void didUpdateWidget(covariant AuraOrb old) {
    super.didUpdateWidget(old);
    if (old.mood != widget.mood) {
      _c.duration = _period;
      _sync();
    }
  }

  void _sync() {
    final reduce = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (widget.mood == OrbMood.paused || reduce) {
      _c.stop();
      _c.value = 0.5;
    } else {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Color get _color => switch (widget.mood) {
        OrbMood.listening => AuraColors.cyan,
        OrbMood.paused => AuraColors.outline,
        OrbMood.danger => AuraColors.crimson,
        OrbMood.done => AuraColors.mint,
      };

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final size = widget.size;
    final orb = AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        final breathe = 0.5 - 0.5 * math.cos(t * 2 * math.pi); // 0..1..0
        final active = widget.mood != OrbMood.paused;
        return SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Expanding ripple rings
              if (active)
                for (final offset in const [0.0, 0.5])
                  _Ripple(
                    progress: (t + offset) % 1.0,
                    color: color,
                    size: size,
                  ),
              // Glow halo
              Container(
                width: size * (0.62 + 0.04 * breathe),
                height: size * (0.62 + 0.04 * breathe),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: active ? 0.28 + 0.2 * breathe : 0.08),
                      blurRadius: 60,
                      spreadRadius: 8,
                    ),
                  ],
                ),
              ),
              // Core
              Transform.scale(
                scale: 1 + (active ? 0.035 * breathe : 0),
                child: Container(
                  width: size * 0.6,
                  height: size * 0.6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      center: const Alignment(-0.3, -0.4),
                      radius: 1.0,
                      colors: [
                        Color.lerp(color, Colors.white, 0.45)!
                            .withValues(alpha: active ? 0.95 : 0.35),
                        color.withValues(alpha: active ? 0.75 : 0.25),
                        Color.lerp(color, AuraColors.background, 0.7)!,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                      width: 1.5,
                    ),
                  ),
                  child: Center(child: child),
                ),
              ),
            ],
          ),
        );
      },
      child: widget.child,
    );

    return Semantics(
      button: widget.onTap != null,
      label: widget.semanticLabel,
      child: widget.onTap == null
          ? orb
          : Pressable(onTap: widget.onTap!, child: orb),
    );
  }
}

class _Ripple extends StatelessWidget {
  const _Ripple({required this.progress, required this.color, required this.size});

  final double progress;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = size * (0.6 + 0.4 * progress);
    return Container(
      width: d,
      height: d,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color.withValues(alpha: 0.35 * (1 - progress)),
          width: 2,
        ),
      ),
    );
  }
}

/// Springy "bubbly" press feedback for any tappable surface.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.onTap, required this.child, this.onLongPress});

  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? 0.95 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: _down ? Curves.easeOut : Curves.elasticOut,
        child: widget.child,
      ),
    );
  }
}

/// Fades and slides its child in once, with an optional stagger delay.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.06),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Rounded card used everywhere.
class AuraCard extends StatelessWidget {
  const AuraCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AuraSpace.lg),
    this.color,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? AuraColors.surface,
        borderRadius: BorderRadius.circular(AuraSpace.radius),
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: child,
    );
    return onTap == null ? card : Pressable(onTap: onTap!, child: card);
  }
}

/// Small rounded label, e.g. "Listening" or "After beta".
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.pulse = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AuraSpace.pill),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: 15, color: color)
          else
            _Dot(color: color, pulse: pulse),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  const _Dot({required this.color, required this.pulse});

  final Color color;
  final bool pulse;

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _Dot old) {
    super.didUpdateWidget(old);
    if (widget.pulse && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.pulse) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: widget.pulse
          ? Tween(begin: 0.35, end: 1.0).animate(_c)
          : const AlwaysStoppedAnimation(1),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Round tinted icon, used at the start of list rows.
class IconBubble extends StatelessWidget {
  const IconBubble({super.key, required this.icon, required this.color, this.size = 44});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: color, size: size * 0.5),
    );
  }
}

/// Initial-letter avatar for contacts.
class InitialAvatar extends StatelessWidget {
  const InitialAvatar({super.key, required this.name, this.size = 44});

  final String name;
  final double size;

  static const _palette = [
    AuraColors.cyan,
    AuraColors.mint,
    AuraColors.amber,
    Color(0xFFB69CFF),
    Color(0xFFFF8FB1),
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    final color = _palette[trimmed.hashCode.abs() % _palette.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        shape: BoxShape.circle,
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: color,
          fontSize: size * 0.4,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// A simple tappable settings/info row.
class AuraRow extends StatelessWidget {
  const AuraRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AuraText.heading),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: AuraText.label.copyWith(fontWeight: FontWeight.w400)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
    return onTap == null
        ? row
        : InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AuraSpace.radiusSm),
            child: row,
          );
  }
}

/// Section heading above a group of cards.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, AuraSpace.xl, 4, AuraSpace.md),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: AuraText.label.copyWith(
                fontSize: 14,
                color: AuraColors.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Friendly words for each sound class.
String soundName(IncidentKind kind) => switch (kind) {
      IncidentKind.gunshot => 'Gunshot',
      IncidentKind.glassBreak => 'Breaking glass',
      IncidentKind.explosion => 'Explosion',
      IncidentKind.collision => 'Crash',
      IncidentKind.manualSos => 'SOS button',
    };

IconData soundIcon(IncidentKind kind) => switch (kind) {
      IncidentKind.gunshot => Icons.graphic_eq_rounded,
      IncidentKind.glassBreak => Icons.broken_image_outlined,
      IncidentKind.explosion => Icons.local_fire_department_rounded,
      IncidentKind.collision => Icons.car_crash_rounded,
      IncidentKind.manualSos => Icons.sos_rounded,
    };
