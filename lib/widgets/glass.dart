import 'package:flutter/material.dart';
import 'sketch_painter.dart';

class GlassBackground extends StatelessWidget {
  final Widget child;
  const GlassBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1F1F1F), Color(0xFF0D0D0D)],
        ),
      ),
      child: child,
    );
  }
}

class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final BorderRadius radius;
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = const BorderRadius.all(Radius.circular(28)),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: Colors.white.withValues(alpha: .15), width: 1),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class GlassCircle extends StatelessWidget {
  final double size;
  final Widget child;
  final VoidCallback? onTap;
  final Color? glow;
  final Color? color;

  const GlassCircle({
    super.key,
    required this.size,
    required this.child,
    this.onTap,
    this.glow,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: .25), width: 1.5),
        ),
        child: ClipOval(
          child: CustomPaint(
            painter: CrossHatchPainter(
              color: color ?? Colors.white.withValues(alpha: .12),
              spacing: 6,
            ),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const GlassIconButton({super.key, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GlassCircle(
      size: 44,
      onTap: onTap,
      child: Icon(icon, size: 22, color: Colors.white.withValues(alpha: .7)),
    );
  }
}
